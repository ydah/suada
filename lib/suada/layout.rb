# frozen_string_literal: true

require "nokogiri"

module Suada
  class Layout < Data.define(:name, :html, :slots, :file, :keys)
    EMPTY_PARTIALS = {} #: partials
    EMPTY_PARTIALS.freeze
    BINDINGS = %w[page total section title deck-title author date].freeze

    attr_reader :partials

    def initialize(section: nil, partials: EMPTY_PARTIALS, **attributes)
      @section = section
      @partials = partials
      @binds_values = !section&.at_css("[data-bind]").nil?
      super(**attributes)
    end

    def copy_section
      section = @section
      return Nokogiri::HTML5.fragment(html).at_css("section") unless section

      section.dup(1, section.document.dup(0))
    end

    def priority = @section&.[]("data-priority").to_i
    def binds_values? = @binds_values
  end
end
