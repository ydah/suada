# frozen_string_literal: true

module Suada
  module Diagram
    NAMES = %w[arrow shape].freeze
    DIRECTIONS = {
      "right" => "rotate(0)", "both" => "rotate(0)", "left" => "rotate(180 160 48)",
      "up" => "translate(0 320) rotate(-90)", "down" => "translate(96 0) rotate(90)"
    }.freeze
    SHAPES = {
      "box" => '<rect x="4" y="4" width="312" height="152" rx="10"/>',
      "pill" => '<rect x="4" y="4" width="312" height="152" rx="76"/>',
      "circle" => '<circle cx="100" cy="100" r="96"/>',
      "diamond" => '<polygon points="160,4 315,110 160,216 5,110"/>'
    }.freeze

    def self.render(part, frame, path, rendered)
      is_arrow = part.name == "arrow"
      variants = is_arrow ? DIRECTIONS.keys : SHAPES.keys
      styles = is_arrow ? %w[solid dashed bold] : %w[outline solid dashed]
      variant = part.variant || variants.fetch(0)
      style = part.style || styles.fetch(0)
      unless variants.include?(variant) && styles.include?(style) && !part.active &&
             (part.children.empty? || part.children.map(&:kind) == [:paragraph])
        raise BuildError.for_frame(frame, path, :accepts, part.line, "invalid #{part.name} options or label",
                                   "use variant=#{variants.join('|')}, style=#{styles.join('|')} and at most one paragraph")
      end

      svg = is_arrow ? arrow(variant) : shape(variant)
      %(<div class="suada-#{part.name}" data-geometry="#{variant}" data-style="#{style}">#{svg}#{rendered.join}</div>)
    end

    def self.arrow(direction)
      size = %w[up down].include?(direction) ? "96 320" : "320 96"
      both = direction == "both"
      label = both ? "Two-way arrow" : "#{direction.capitalize} arrow"
      head = '<polygon points="68,8 4,48 68,88"/>' if both
      <<~HTML
        <svg role="img" aria-label="#{label}" viewBox="0 0 #{size}">
          <g transform="#{DIRECTIONS.fetch(direction)}">
            <path d="M254 48H#{both ? 66 : 4}"/>
            <polygon points="252,8 316,48 252,88"/>#{head}
          </g>
        </svg>
      HTML
    end

    def self.shape(variant)
      size = { "circle" => "200 200", "diamond" => "320 220" }.fetch(variant, "320 160")
      %(<svg role="img" aria-label="#{variant.capitalize}" viewBox="0 0 #{size}">#{SHAPES.fetch(variant)}</svg>)
    end
    private_class_method :arrow, :shape
  end
end
