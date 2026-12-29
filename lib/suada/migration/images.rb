# frozen_string_literal: true

require "digest"
require "net/http"
require_relative "../image_resolver"

module Suada
  module Migration
    # Saves the images that a deck shows from the Web in its folder.
    module Images
      CODE = /^[ \t]*(?<fence>`{3,}|~{3,}).*?^[ \t]*\k<fence>[`~]*[ \t]*$|(?<ticks>(?<!`)`+)(?!`)(?:(?!\n[ \t]*\n).)*?(?<!`)\k<ticks>(?!`)/m
      ADDRESS = %r{(?<before>!\[[^\]\n]*\]\(|"background"\s*:\s*"|^logo:[ \t]*["']?)(?<url>https?://(?:[^\s"'<>()]|'(?=\S)|\([^\s()]*\))+)}
      TYPES = { "image/png" => ".png", "image/jpeg" => ".jpg", "image/gif" => ".gif", "image/webp" => ".webp", "image/svg+xml" => ".svg" }.freeze
      LIMIT = 50 * 1024 * 1024
      REDIRECTS = 5
      private_constant :CODE, :LIMIT, :REDIRECTS

      # Returns the text with local paths, the paths, and the reason for each address that stays as it is.
      def self.download(text, dir)
        saved = {} #: Hash[String, String?]
        failed = {} #: Hash[String, String]
        text = text.gsub(/#{CODE}|#{ADDRESS}/) do |found|
          url = Regexp.last_match(:url)
          next found unless url

          unless saved.key?(url)
            saved[url] = nil
            begin
              saved[url] = save(url, dir)
            rescue UsageError, SystemCallError, IOError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError, Net::HTTPBadResponse, URI::Error => e
              failed[url] = e.is_a?(SystemCallError) ? Hint.system(e) : e.message.lines.first.to_s.chomp
            end
          end
          saved[url] ? "#{Regexp.last_match(:before)}#{saved[url]}" : found
        end
        [text, saved.values.compact, failed]
      end

      # The same address always gets the same name, so that a second run uses the file from the first.
      def self.save(url, dir)
        uri = URI(url)
        base = File.basename(uri.path.to_s, ".*").gsub(/[^A-Za-z0-9_-]+/, "-")[0, 40].to_s.gsub(/\A-+|-+\z/, "")
        name = "#{base.empty? ? 'image' : base}-#{Digest::SHA256.hexdigest(url)[0, 8]}"
        found = TYPES.values.map { |type| "images/#{name}#{type}" }.find { |path| File.file?(File.join(dir, path)) }
        return found if found

        body, type = fetch(uri)
        path = "images/#{name}#{type}"
        FileUtils.mkdir_p(File.join(dir, "images"))
        File.binwrite(File.join(dir, path), body)
        path
      end

      def self.fetch(uri, redirects = REDIRECTS)
        raise UsageError, "the address does not use http or https" unless uri.is_a?(URI::HTTP) && uri.host

        target = nil #: URI::Generic?
        Net::HTTP.start(uri.hostname.to_s, uri.port, use_ssl: uri.scheme == "https", open_timeout: 10, read_timeout: 30) do |http|
          http.request_get(uri.request_uri, "Accept" => TYPES.keys.join(", ")) do |response|
            case response
            when Net::HTTPSuccess then return [read(response), extension(response, uri)]
            when Net::HTTPRedirection then target = URI.join(uri.to_s, response["location"].to_s)
            else raise UsageError, "the server answered #{response.code}"
            end
          end
        end
        raise UsageError, "the address redirects too often" unless target && redirects.positive?

        fetch(target, redirects - 1)
      end

      def self.read(response)
        body = +"".b
        response.read_body do |part|
          body << part
          raise UsageError, "the file is larger than #{LIMIT / 1024 / 1024} MB" if body.bytesize > LIMIT
        end
        body
      end

      # Some servers send every file as plain data.
      def self.extension(response, uri)
        type = response.content_type.to_s
        name = File.extname(uri.path.to_s).downcase
        TYPES.fetch(type) do
          next name if %w[application/octet-stream binary/octet-stream text/plain].include?(type) && ImageResolver::EXTENSIONS.include?(name)

          raise UsageError, "it is not a PNG, JPEG, GIF, WebP or SVG image#{" (#{type})" unless type.empty?}"
        end
      end
      private_class_method :save, :fetch, :read, :extension
    end
  end
end
