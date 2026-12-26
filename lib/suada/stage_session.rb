# frozen_string_literal: true

require_relative "stage_plan"
require_relative "run_store"

module Suada
  class StageSession
    VERSION = "suada.stage/1"
    EMPTY = {"laser" => nil, "strokes" => Array.new.freeze}.freeze

    attr_reader :deck

    def initialize(deck, route: nil, record_run: false, recoverable: false, resume: nil, limit: nil, from: nil,
                   clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) })
      raise UsageError, "choose a stage edition for a route" if route && deck.purpose == "public"

      @deck = deck
      @plan = StagePlan.new(deck)
      @store = RunStore.new(deck, resume)
      @clock, @lock = clock, Mutex.new
      @commands = Set.new
      @epoch = SecureRandom.hex(16)
      @overlay, @direction = EMPTY, 0
      @recoverable = recoverable || !resume.nil?
      @record = record_run
      @saved = @clock.call
      @names = deck.step_names
      @state = {"revision" => 0, "seq" => 0, "elapsedMs" => 0, "route" => route || "main", "sections" => {}, "slides" => {},
                "blackout" => false, "running" => false, "ended" => false, "fallback" => false, "partial" => !from.nil?, "longestDetourMs" => 0}
      if resume
        restore(route)
      else
        keys = @plan.routes[@state["route"]]
        raise UsageError, "Unknown route #{@state["route"]}\n#{Hint.near(@state["route"], @plan.routes.keys, "")}".strip unless keys
        raise UsageError, "--from must name a slide on the route" if from && !keys.include?(from)
        raise UsageError, "Use a positive --limit, e.g. 5m" if limit && !PlannedTime.parse(limit).to_i.positive?

        @state.merge!(@plan.position(from || keys.first))
        @state["limitMs"] = (limit && PlannedTime.parse(limit)) || @plan.remaining(@state["route"], from, {}, {}) || deck.settings[:time]
        @store.start(deck, @state["route"], @state["limitMs"], @record) if @record || @recoverable
        schedule
      end
      @statistics = @plan.routes.keys.to_h { |name| [name, @store.statistics(name)] }
      commit(resume ? "pause" : "start", resume ? "restore" : "initial")
    end

    def snapshot(controller: true)
      @lock.synchronize { tick; view(controller) }
    end

    def share(team, follow)
      @lock.synchronize do
        @operator = "controller" if team
        @follow = follow
        update_follow
      end
    end

    def shared_position
      @lock.synchronize { @shared_position }
    end

    def timing(cue = nil)
      @lock.synchronize do
        tick
        @cue = cue == "clear" ? nil : cue if cue
        limit = @state["limitMs"]
        {"remainingMs" => limit && (limit - @state["elapsedMs"]), "running" => @state["running"], "cue" => @cue}
      end
    end

    def command(request, seat: "controller")
      @lock.synchronize do
        tick
        raise ArgumentError unless request.is_a?(Hash) && request["version"] == VERSION
        id = request["commandId"]
        raise ArgumentError unless id.is_a?(String) && id.bytesize.between?(1, 128)
        if !@state["ended"] && request["sessionId"] == @store.id && request["epoch"] == @epoch &&
           request["baseRevision"] == @state["revision"] && @commands.add?(id)
          intent = request["intent"]
          if intent == "handoff"
            if seat == "controller" && @operator
              @operator = @operator == "controller" ? "copresenter" : "controller"
              @epoch = SecureRandom.hex(16)
              @state["revision"] += 1
            end
          elsif seat == (@operator || "controller") && (seat == "controller" || !%w[stop delete reset].include?(intent))
            apply(request)
          end
        end
        view(true)
      end
    end

    def history
      @lock.synchronize do
        @store.history.each do |run|
          budget = @plan.section_budget(run.fetch("route"))
          run["overruns"] = run["sections"].to_h.filter_map do |section, actual|
            planned = budget[section.to_i]
            next unless planned && planned.positive? && actual > planned

            [@deck.settings.fetch(:sections).fetch(section.to_i).fetch("name"), actual - planned]
          end.sort_by { |pair| -pair.last }
        end
      end
    end

    private

    def update_follow
      deck = @follow
      return unless deck

      key, number = @state.values_at("key", "step")
      slide = deck.slides.find { |item| item.key == key }
      return unless slide

      name = @names[key]&.key(number)
      step = name ? deck.step_names.dig(key, name) : number
      @shared_position = {"key" => key, "step" => step}.freeze if step && step.between?(1, slide.steps.size)
    end

    def restore(route)
      state = @store.restore
      raise UsageError, "Choose the original route to resume" if route && route != state["route"]
      raise UsageError, "Invalid checkpoint route" unless @plan.routes.key?(state["route"])

      @plan.position(state["key"], state["step"])
      @record = state.fetch("record")
      @store.reconcile(state.fetch("seq")) if @record
      @state.merge!(state.except("version", "inputDigest", "sessionId", "record"))
      @state.merge!("blackout" => true, "running" => false, "ended" => false, "restored" => true, "partial" => true)
    rescue ArgumentError, KeyError
      raise UsageError, "Invalid checkpoint; use your backup instead"
    end

    def tick
      now = @clock.call
      if (since = @since)
        delta = now - since
        @since = now
        @state["elapsedMs"] += delta
        unless @state["returnTo"]
          sections = @state["sections"]
          section = @plan.section(@state["key"])
          sections[section] = sections.fetch(section, 0) + delta if section
          slides = @state["slides"]
          key = @state["key"]
          slides[key] = slides.fetch(key, 0) + delta
        end
      end
      if (auto = @auto) && now >= auto && !@state["ended"]
        @auto = nil
        advance("next", "auto")
      elsif @recoverable && @since && now - @saved >= 5_000
        @store.save(@state, nil, checkpoint: true)
        @saved = now
      end
    end

    def view(controller)
      public_state = @state.slice("revision", "key", "step", "blackout", "ended", "fallback")
                           .merge("epoch" => @epoch, "version" => VERSION, "direction" => @direction, "overlay" => @overlay)
      return public_state unless controller

      route = @state["route"]
      current = (@state["returnTo"] || @state)["key"]
      estimate = @plan.remaining(route, current, @state, @statistics.fetch(route))
      savings = {} #: Hash[String, Integer]
      @plan.routes.each_key do |candidate|
        other = @plan.remaining(candidate, current, @state, @statistics.fetch(candidate))
        savings[candidate] = estimate - other if other && estimate && estimate > other
      end
      alternatives = @plan.routes.keys.to_h { |name| [name, @plan.resolve(@state, name, "next")] }
      @state.merge(public_state).merge("operator" => @operator, "cue" => @cue, "sectionBudget" => @plan.section_budget(route), "alternatives" => alternatives,
        "slides" => @state["slides"].dup, "sections" => @state["sections"].dup, "sessionId" => @store.id, "next" => alternatives[route],
        "warning" => @store.warning, "savedAt" => @store.saved_at, "estimateMs" => estimate, "savingsMs" => savings,
        "statistics" => @statistics.fetch(route), "titles" => @plan.titles, "routes" => @plan.routes.keys, "budget" => @plan.budgets[route])
    end

    def apply(request)
      intent = request["intent"]
      case intent
      when "next", "prev", "first", "last" then return advance(intent, intent)
      when "detour", "jump"
        target = @plan.position(request["key"], request.fetch("step", 1))
        return if target == @state.slice("key", "step")

        if intent == "detour" && !@state["returnTo"]
          @state["returnTo"] = @state.slice("key", "step", "route", "stepName")
          @state["detourAt"] = @state["elapsedMs"]
        end
        return move(target, intent)
      when "return"
        target = @state.delete("returnTo")
        return unless target

        @state["longestDetourMs"] = [@state["longestDetourMs"], @state["elapsedMs"] - @state.delete("detourAt")].max
        @state["route"] = @state.delete("pendingRoute") || target["route"]
        return move(target.slice("key", "step"), intent)
      when "route"
        raise ArgumentError unless @plan.routes.key?(request["route"])

        @state[@state["returnTo"] ? "pendingRoute" : "route"] = request["route"]
        @state["partial"] = true
      when "reset"
        return reset
      when "start", "pause", "stop"
        running = intent == "start"
        return if @state["running"] == running && intent != "stop"

        @since = running ? @clock.call : nil
        @state["running"] = running
        @state["ended"] = true if intent == "stop"
        intent = "resume" if running
      when "blackout", "project"
        return if intent == "blackout" && @state["restored"]

        @state["blackout"] = intent != "project" && !@state["blackout"]
        @state.delete("restored")
        @auto = nil
        intent = "blackout"
      when "fallback"
        @state["fallback"] = !@state["fallback"]
        @auto = nil
      when "overlay"
        @overlay = validated_overlay(request["overlay"])
        return
      when "delete"
        @store.delete(request["id"])
        @statistics = @plan.routes.keys.to_h { |name| [name, @store.statistics(name)] }
        return
      else raise ArgumentError
      end
      commit(intent, request["intent"])
    end

    def reset
      @since = @auto = nil
      @state["running"] = false
      @state["partial"] = true
      commit("stop", "reset")
      @store = RunStore.new(@deck, nil)
      @store.start(@deck, @state["route"], @state["limitMs"], @record) if @record || @recoverable
      @state.merge!("seq" => 0, "elapsedMs" => 0, "slides" => {}, "sections" => {}, "longestDetourMs" => 0)
      @state["detourAt"] = 0 if @state["returnTo"]
      @state["partial"] = @state["step"] != 1 || @state["key"] != @plan.routes.fetch(@state["route"]).first
      commit("start", "reset")
    end

    def advance(intent, cause)
      target = @plan.resolve(@state, @state["route"], intent)
      move(target, cause) if target && target != @state.slice("key", "step")
    end

    def move(target, cause)
      @direction = %w[next prev auto].include?(cause) ? @plan.direction(@state, target) : 0
      @state.merge!(target)
      @state["fallback"] = false
      @overlay = EMPTY
      @auto = nil
      schedule unless %w[prev return].include?(cause)
      commit("move", cause)
    end

    def schedule
      delay = @plan.delay(@state)
      @auto = @clock.call + delay if delay && !@state["blackout"]
    end

    def commit(kind, cause)
      update_follow
      @state["revision"] += 1
      return unless @record || @recoverable

      @state["seq"] += 1
      @state["stepName"] = @names[@state["key"]]&.key(@state["step"])
      event = @state.slice("seq", "key", "step", "stepName", "route", "blackout").merge("kind" => kind, "cause" => cause, "atMs" => @state["elapsedMs"])
      complete = @record && !@state["partial"] && !@state["returnTo"] && @plan.resolve(@state, @state["route"], "next").nil?
      @store.save(@state, event, checkpoint: @recoverable, complete:)
      @saved = @clock.call
    end

    def validated_overlay(data)
      point = ->(xy) { xy.is_a?(Array) && xy.size == 2 && xy.all? { |n| n.is_a?(Numeric) && n.between?(0, 1) } }
      raise ArgumentError unless data.is_a?(Hash) && data.except("zoom").keys.sort == %w[laser strokes]
      raise ArgumentError unless [true, false].include?(data.fetch("zoom", false))
      raise ArgumentError unless data["laser"].nil? || point.call(data["laser"])
      raise ArgumentError unless data["strokes"].is_a?(Array) && data["strokes"].all? { |line| line.is_a?(Array) && line.all?(&point) }

      data
    end
  end
end
