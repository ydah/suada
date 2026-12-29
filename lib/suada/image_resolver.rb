# frozen_string_literal: true

require "digest"
require "pathname"
require "uri"

module Suada
  class ImageResolver
    EXTENSIONS = %w[.png .jpg .jpeg .gif .webp .svg].freeze
    ABSOLUTE_LENGTH = /\A(?:\d+(?:\.\d+)?|\.\d+)(?:px|pt|pc|mm|cm|in|Q)?\z/i
    LENGTH = /\A(?:\d+(?:\.\d+)?|\.\d+)(?:[a-z]+|%)?\z/i
    LOCAL = "use a supported local file inside the deck directory"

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
        remote = kind == "image" && src.match?(%r{\Ahttps?://}i)
        fail_asset!(src, line, slide, "expected a local relative #{kind} path", remote ? "run suada migrate FILE --download to save it in images/, or use a file inside the deck directory" : LOCAL)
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
        known = actual.all? { |extension| extensions.include?(extension) }
        fail_asset!(src, line, slide, "#{kind} must be a supported file inside the deck directory", known ? LOCAL : "save it in one of these formats: #{extensions.join(', ')}")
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
      fail_asset!(src, line, slide, Hint.system(e), near(src, local.to_s, extensions))
    end

    private

    # Suggests a file next to the missing one, with the escapes that Markdown needs.
    def near(src, local, extensions)
      root = File.dirname(File.expand_path(@path))
      folder = File.dirname(File.absolute_path(local, root))
      return LOCAL unless File.join(folder, "").start_with?(File.join(root, "")) && File.directory?(folder)

      names = Dir.children(folder).select { |name| extensions.include?(File.extname(name).downcase) }
      Hint.near(File.basename(src), names.map { |name| name.gsub(/[ ()%#?]/) { |char| format("%%%02X", char.ord) } }, LOCAL)
    end

    def validate_svg(bytes, src, line, slide)
      root = Nokogiri::XML(bytes) { |options| options.strict.nonet }.root
      if root && root.name == "svg" && root.namespace&.href == "http://www.w3.org/2000/svg"
        # Browsers take the proportions from the view box when a length is missing or relative, such as 100% or 1em.
        box = root["viewBox"].to_s.strip.split(/[\s,]+/).map { |number| Float(number, exception: false) }
        length = box.size == 4 && box.all? && box.last(2).all? { |side| side.to_f.positive? } ? LENGTH : ABSOLUTE_LENGTH
        return if %w[width height].all? { |name| (value = root[name]) ? value.match?(length) && value.to_f.positive? : length == LENGTH }
      end

      fail_asset!(src, line, slide, "SVG needs its SVG namespace, and a viewBox or positive absolute width and height")
    rescue Nokogiri::XML::SyntaxError
      fail_asset!(src, line, slide, "invalid SVG document")
    end

    def fail_asset!(src, line, slide, message, help = LOCAL)
      raise BuildError.for_frame(slide, @chapter, :asset, line, "#{message}: '#{src}'", help)
    end
  end
end
