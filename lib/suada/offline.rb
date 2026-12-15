# frozen_string_literal: true

require "uri"

module Suada
  module Offline
    def self.walk(deck, width, height)
      script = File.read(File.join(__dir__ || raise, "assets", "offline.js"))
      visits = [] #: Array[visit]
      BrowserOutput.with_distribution(deck, width, height) do |page, http, single|
        { "http" => http, "file" => single }.each do |format, url|
          page.go_to(url)
          deck.slides.each_with_index do |slide, index|
            slide.steps.each do |step|
              details = page.evaluate(script, index, step.number, slide.key)
              visits << { "format" => format, "key" => slide.key, "slide" => index + 1, "step" => step.number,
                          "status" => details["errors"].empty? ? "pass" : "fail", "errors" => details["errors"], "links" => details["links"] }
            end
          end
        end
      end
      visits
    end
  end
end
