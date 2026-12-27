# frozen_string_literal: true

require "digest"
require "pathname"
require "uri"

module Suada
  class ImageResolver
    EXTENSIONS = %w[.png .jpg .jpeg .gif .webp .svg].freeze
    ABSOLUTE_LENGTH = /\A(?:\d+(?:\.\d+)?|\.\d+)(?:px|pt|pc|mm|cm|in|Q)?\z/i

    attr_reader :assets, :stamps

    def self.stamp(path, real = nil)
      real ||= File.realpath(path)
      stat = File.stat(real)
      [real, stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime]
    rescue SystemCallError
      nil
    end

    # chapter is the file that contains the slide. Errors name it. Resolvers share digests, so that a repeated image is read once.
    def initialize(path, track: false, chapter: path, digests: {})
      @path = path
      @chapter = chapter
      @assets = {}
      @track = track
      @stamps = {}
      @digests = digests
    end

    # A standalone file is already relative to the deck. A path in the text is still relative to its chapter.
    def resolve(src, line, slide, extensions: EXTENSIONS, inline: false)
      kind = extensions == EXTENSIONS ? "image" : "media"
      if src.match?(%r{\A(?:/|[a-z][a-z0-9+.\-]*:)|[?#\\\x00]}i)
        fail_asset!(src, line, slide, "expected a local relative #{kind} path")
      end
      local = URI::RFC2396_PARSER.unescape(src)
      if !local.valid_encoding? || local.match?(%r{\A(?:/|[a-z][a-z0-9+.\-]*:)|[?#\\\x00]}i)
        fail_asset!(src, line, slide, "invalid #{kind} path")
      end
      folder = File.dirname(File.expand_path(@chapter))
      root = File.dirname(File.expand_path(@path))
      local = File.join(Pathname(folder).relative_path_from(root).to_s, local) if inline && folder != root
      # Finding the real path is slow, and most slides have no image.
      directory = @directory ||= File.realpath(File.dirname(@path))
      path = File.realpath(File.join(directory, local))
      actual = [File.extname(local).downcase, File.extname(path).downcase]
      unless path.start_with?(File.join(directory, "")) && File.file?(path) && !File.identical?(@path, path) &&
             actual.all? { |extension| extensions.include?(extension) }
        fail_asset!(src, line, slide, "#{kind} must be a supported file inside the deck directory")
      end
      if actual.include?(".vtt")
        text = File.binread(path).force_encoding(Encoding::UTF_8)
        unless text.valid_encoding? && /\A\uFEFF?WEBVTT(?:[ \t]|\r?\n|\z)/.match?(text)
          fail_asset!(src, line, slide, "captions require UTF-8 WebVTT with a WEBVTT header")
        end
      end
      asset = File.absolute_path(local, File.dirname(@path))
      stamp = self.class.stamp(asset, path)
      @stamps[asset] = stamp if @track
      digest = @digests[stamp] ||= if actual.include?(".svg")
                                    bytes = File.binread(path)
                                    validate_svg(bytes, src, line, slide)
                                    Digest::SHA256.hexdigest(bytes)
                                  else
                                    Digest::SHA256.file(path).hexdigest
                                  end
      destination = "assets/#{digest[0, 16]}-#{File.basename(local)}"
      @assets[destination] = asset
      # The output filename is literal. HTML URLs must escape filename characters such as percent.
      destination.split("/").map { |part| URI.encode_uri_component(part) }.join("/")
    rescue SystemCallError => e
      fail_asset!(src, line, slide, Hint.system(e))
    end

    private

    def validate_svg(bytes, src, line, slide)
      root = Nokogiri::XML(bytes) { |options| options.strict.nonet }.root
      return if root && root.name == "svg" && root.namespace&.href == "http://www.w3.org/2000/svg" &&
                %w[width height].all? { |name| (length = root[name]) && length.match?(ABSOLUTE_LENGTH) && length.to_f.positive? }

      fail_asset!(src, line, slide, "SVG needs its SVG namespace and positive absolute width and height")
    rescue Nokogiri::XML::SyntaxError
      fail_asset!(src, line, slide, "invalid SVG document")
    end

    def fail_asset!(src, line, slide, message)
      raise BuildError.for_frame(slide, @chapter, :asset, line, "#{message}: '#{src}'",
                                 "use a supported local file inside the deck directory")
    end
  end
end
