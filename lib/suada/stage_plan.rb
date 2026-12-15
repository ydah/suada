# frozen_string_literal: true

require_relative "planned_time"

module Suada
  class StagePlan
    attr_reader :routes, :titles, :budgets

    def initialize(deck)
      @slides = deck.slides.to_h { |slide| [slide.key, slide] }
      @titles = @slides.transform_values(&:title)
      @index = @slides.keys.each_with_index.to_h
      @sections = deck.settings[:sections].to_a
      @routes = deck.routes.transform_values { |route| route.fetch("slides") }
      @budgets = deck.routes.transform_values { |route| route["budget"].to_h.transform_values { |time| PlannedTime.parse(time) } }
      @routes = {"main" => @slides.reject { |_, slide| slide.settings[:skip] }.keys} if @routes.empty?
      main = @routes["main"]
      raise UsageError, "set a nonempty main route" unless main && !main.empty?

      @routes.each do |name, keys|
        order = name == "main" ? @index.keys : main
        unless order.intersection(keys) == keys && keys.last == main.last
          raise UsageError, "route #{name} must preserve order and include #{main.last}"
        end
      end
    end

    def position(key, step = 1)
      slide = @slides[key]
      raise ArgumentError unless slide && step.is_a?(Integer) && step.between?(1, slide.steps.size)

      {"key" => key, "step" => step}
    end

    def resolve(pos, route, intent)
      keys = @routes.fetch(route)
      key, step = pos.values_at("key", "step")
      case intent
      when "first" then position(keys.first)
      when "last" then position(keys.last, @slides.fetch(keys.last).steps.size)
      when "next"
        return position(key, step + 1) if step < @slides.fetch(key).steps.size

        target = keys.find { |k| @index.fetch(k) > @index.fetch(key) }
        position(target) if target
      when "prev"
        if step == 1
          key = keys.reverse.find { |k| @index.fetch(k) < @index.fetch(key) }
          return unless key

          step = @slides.fetch(key).steps.size
        else
          step -= 1
        end
        step -= 1 while step > 1 && @slides.fetch(key).steps.fetch(step - 1).auto
        position(key, step)
      end
    end

    def direction(from, to)
      delta = @index.fetch(to["key"]) - @index.fetch(from["key"])
      return to["step"] <=> from["step"] if delta.zero? && (to["step"] - from["step"]).abs == 1

      delta.abs == 1 ? delta : 0
    end

    def delay(pos)
      @slides.fetch(pos["key"]).steps[pos["step"]]&.auto
    end

    def section(key)
      index = @index.fetch(key)
      @sections.index { |s| index.between?(s.fetch("start"), s.fetch("end")) }&.to_s
    end

    def section_budget(route)
      budget = @budgets[route]
      @sections.map do |entry|
        if !budget || budget.empty?
          entry.fetch("plannedMs")
        else
          budget.sum { |key, ms| @index.fetch(key).between?(entry.fetch("start"), entry.fetch("end")) ? ms.to_i : 0 }
        end
      end
    end

    def remaining(route, current, spent, statistics)
      keys = @routes.fetch(route).drop_while { |key| current && @index.fetch(key) < @index.fetch(current) }
      groups = keys.group_by { |key| section(key) }
      groups.sum do |number, group|
        times = group.map { |key| statistics.dig(key, "medianMs") || @budgets.dig(route, key) }
        if times.any?(&:nil?)
          planned = number && @sections.fetch(number.to_i)["plannedMs"]
          break unless planned&.positive?

          [planned - spent.dig("sections", number).to_i, 0].max
        else
          group.zip(times).sum { |key, time| [time - (key == current ? spent.dig("slides", key).to_i : 0), 0].max }
        end
      end
    end
  end
end
