# frozen_string_literal: true

require "cgi/escape"
require "rouge"
require_relative "image_resolver"
require_relative "motion/glyphs"

module Suada
  module Renderer
    Slide = Data.define(:key, :number, :index, :html, :notes, :settings, :title, :layout, :steps)
    Step = Data.define(:number, :html, :auto, :transition, :fx, :layout)
    module_function

    def render(checked)
      checked => Deck::Checked
      Deck::Rendered.render(checked)
    end

    def render_slide(source, frames, index, path, images, settings, keyer)
      title = nil
      steps = frames.map do |frame|
        step = frame.step
        transition = step.attrs.fetch(:transition) do
          step.number == 1 ? source.settings.fetch(:transition, settings.fetch(:transition, "cut")) : "morph"
        end
        root = slide_html(frame, index, path, images)
        root["data-step"] = step.number.to_s
        root["data-steps"] = frames.size.to_s
        root["data-transition"] = transition
        root["data-auto"] = step.attrs[:auto].to_s if step.attrs[:auto]
        keyer.apply(root, frame, transition)
        title ||= root.at_css(".slot-title")&.text.to_s
        Step.new(step.number, root.to_html, step.attrs[:auto], transition, nil, frame.layout.name)
      end
      Slide.new(source.key, source.number, index, steps.map(&:html).join, source.notes, source.settings,
                title, steps.first.layout, steps.freeze)
    end

    def slide_html(slide, index, path, images)
      section = Nokogiri::HTML5.fragment(slide.layout.html).at_css("section")
      section.add_class("suada-slide")
      section["data-slide-key"] = slide.source.key
      section["data-slide-index"] = index.to_s
      section["data-layout"] = slide.layout.name
      empty = slide.assigned.select { |_name, items| items.empty? }.keys
      section.remove_attribute("data-empty-slots")
      section["data-empty-slots"] = empty.join(" ") unless empty.empty?
      section.css("slot").each do |node|
        name = node["name"]
        items = slide.assigned.fetch(name)
        if items.empty?
          node.remove
        else
          node.replace(render_slot(slide.layout.slots.fetch(name), items, slide, path, images))
        end
      end
      slide.step.callouts.each do |call|
        node = Nokogiri::XML::Node.new("div", section.document)
        node["class"] = "suada-call"
        node["data-on"] = call.targets.join(" ")
        node["data-tone"] = call.tone if call.tone
        node["data-below"] = "" if call.below
        node["data-suada-line"] = call.line.to_s
        node.inner_html = call.inline_html
        section.add_child(node)
      end
      section.css("a[href]").each do |link|
        next unless link["href"].match?(%r{\Ahttps?:}i)

        link["target"] = "_blank"
        link["rel"] ||= "noopener"
      end
      section
    end

    def render_slot(slot, items, slide, path, images)
      css_class = "slot-#{slot.name}"
      case slot.accepts
      in :inline
        %(<span class="#{css_class}">#{items.map(&:inline_html).join}</span>)
      in :blocks | :list
        %(<div class="#{css_class}">#{items.map(&:html).join}</div>)
      in :image
        tags = items.map do |part|
          %(<img src="#{CGI.escapeHTML(images.resolve(part, slide))}" alt="#{CGI.escapeHTML(part.alt)}">)
        end
        %(<div class="#{css_class}">#{tags.join}</div>)
      in :code
        items.map { |part| render_code(part, css_class, slide, path) }.join
      end
    end

    def render_code(part, css_class, slide, path)
      lexer = Rouge::Lexer.find(part.lang) unless part.lang.to_s.empty?
      if part.lang && !lexer
        Checker.fail_slide!(slide, path, :parse, part.line, "unknown code language '#{part.lang}'",
                            "choose a Rouge language or omit the language tag")
      end
      html = lexer ? Rouge::Formatters::HTML.new.format(lexer.lex(part.source)) : CGI.escapeHTML(part.source)
      pre = Nokogiri::HTML5.fragment(%(<pre class="#{css_class}"><code>#{html}</code></pre>)).at_css("pre")
      code = pre.at_css("code")
      code["class"] = "language-#{part.lang} highlight" if lexer
      part.attrs.slice(:k, :from, :in, :delay).each { |name, value| pre["data-#{name}"] = value.to_s }
      pre["data-suada-line"] = part.line.to_s unless part.attrs.empty?
      if part.attrs[:glyphs]
        pre["data-suada-glyphs"] = ""
        pre["data-suada-flow"] = "" if part.attrs[:flow]
        Motion::Glyphs.render(code, slide, path, part)
      end
      pre.to_html
    end
  end
end
