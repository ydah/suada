# frozen_string_literal: true

require "digest"
require "uri"

module Suada
  class ImageResolver
    EXTENSIONS = %w[.png .jpg .jpeg .gif .webp .svg].freeze
    ABSOLUTE_LENGTH = /\A(?:\d+(?:\.\d+)?|\.\d+)(?:px|pt|pc|mm|cm|in|Q)?\z/i

    attr_reader :assets

    def initialize(path)
      @path = path
      @directory = File.realpath(File.dirname(path))
      @assets = {}
    end

    def resolve(image, slide)
      src = image.src
      if src.match?(%r{\A(?:/|[a-z][a-z0-9+.\-]*:)|[?#\\\x00]}i)
        fail_image!(image, slide, "expected a local relative image path")
      end
      local = URI::DEFAULT_PARSER.unescape(src)
      if !local.valid_encoding? || local.match?(%r{\A(?:/|[a-z][a-z0-9+.\-]*:)|[?#\\\x00]}i)
        fail_image!(image, slide, "invalid image path")
      end
      path = File.realpath(File.join(@directory, local))
      extensions = [File.extname(local).downcase, File.extname(path).downcase]
      unless path.start_with?(File.join(@directory, "")) && File.file?(path) && !File.identical?(@path, path) &&
             extensions.all? { |extension| EXTENSIONS.include?(extension) }
        fail_image!(image, slide, "image must be a supported file inside the deck directory")
      end
      digest = if extensions.include?(".svg")
                 bytes = File.binread(path)
                 validate_svg(bytes, image, slide)
                 Digest::SHA256.hexdigest(bytes)
               else
                 Digest::SHA256.file(path).hexdigest
               end
      destination = "assets/#{digest[0, 16]}-#{File.basename(local)}"
      @assets[destination] = File.expand_path(local, File.dirname(@path))
      # The output filename is literal. HTML URLs must escape filename characters such as percent.
      destination.split("/").map { |part| URI.encode_uri_component(part) }.join("/")
    rescue SystemCallError => e
      fail_image!(image, slide, e.message)
    end

    private

    def validate_svg(bytes, image, slide)
      root = Nokogiri::XML(bytes) { |options| options.strict.nonet }.root
      return if root && root.name == "svg" && root.namespace&.href == "http://www.w3.org/2000/svg" &&
                %w[width height].all? { |name| (length = root[name]) && length.match?(ABSOLUTE_LENGTH) && length.to_f.positive? }

      fail_image!(image, slide, "SVG needs its SVG namespace and positive absolute width and height")
    rescue Nokogiri::XML::SyntaxError
      fail_image!(image, slide, "invalid SVG document")
    end

    def fail_image!(image, slide, message)
      Checker.fail_slide!(slide, @path, :asset, image.line, "#{message}: '#{image.src}'",
                          "use a readable local #{EXTENSIONS.join(', ')} image")
    end
  end
end
