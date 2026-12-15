# frozen_string_literal: true

module Suada
  module Interactive
    NAMES = %w[countdown reveal picker].freeze

    def self.render(part, frame, path, rendered)
      invalid = lambda do |help|
        raise BuildError.for_frame(frame, path, :accepts, part.line, "invalid content for '#{part.name}'", help)
      end
      invalid.call("remove active from '#{part.name}'") if part.active

      kinds = part.children.map(&:kind)
      case part.name
      when "countdown"
        paragraph = Nokogiri::HTML5.fragment(rendered.join).at_css("p")
        time = paragraph&.text.to_s.strip
        unless kinds == [:paragraph] && paragraph&.children&.all?(&:text?) && /\A\d{2}:[0-5]\d\z/.match?(time) && time != "00:00"
          invalid.call("write a plain duration from 00:01 through 99:59 in MM:SS format")
        end
        seconds = (time[0, 2].to_i * 60) + time[3, 2].to_i
        body = %(<button type="button" disabled data-seconds="#{seconds}">#{time}</button>)
      when "reveal"
        invalid.call("write two paragraphs for the question and answer") unless kinds == %i[paragraph paragraph]
        body = %(#{rendered.first}<button type="button" hidden>Show answer</button>#{rendered.last})
      when "picker"
        list = Nokogiri::HTML5.fragment(rendered.join)
        items = list.css("li")
        unless kinds == [:list] && !list.at_css("li li") && items.count >= 2 && items.all? { |item| !item.text.strip.empty? }
          invalid.call("write one flat list with at least two labeled choices")
        end
        body = %(#{rendered.first}<button type="button" hidden>Pick one</button>)
      end
      %(<div class="suada-#{part.name}">#{body}</div>)
    end
  end
end
