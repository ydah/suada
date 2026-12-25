# frozen_string_literal: true

require "digest"
require "fileutils"
require "tmpdir"
require "pathname"
require_relative "../output_lock"
require_relative "static"
require_relative "../build_record"

module Suada
  module Emitter
    module Distribution
      ASSETS = File.expand_path("../assets", __dir__ || raise)
      Result = Data.define(:out_dir, :slide_count)

      # The preview serves slides from memory. Pass pages: false to omit their fragments and the text outline.
      def self.write(rendered, out:, cover: true, manifest_version: 2, reader: false, record: false, base_url: nil, pages: true)
        rendered.plugins.ensure_support!("html")
        path = Pathname(out)
        manifest = Manifest.for(rendered, version: manifest_version)
        FileUtils.mkdir_p(path.dirname)
        Dir.mktmpdir(".suada-build-", path.dirname) do |stage|
          if pages
            FileUtils.mkdir_p(File.join(stage, "slides"))
            manifest.fetch(:slides).each_with_index do |entry, index|
              slide = rendered.slides.fetch(index)
              File.write(File.join(stage, entry.fetch(:src)), slide.html)
            end
            File.binwrite(File.join(stage, "outline.html"), Static.outline(rendered))
          end
          rendered.assets.each do |relative, source|
            target = File.join(stage, relative)
            FileUtils.mkdir_p(File.dirname(target))
            FileUtils.copy_file(source, target)
            digest = Digest::SHA256.file(target).hexdigest[0, 16]
            unless File.basename(relative).start_with?("#{digest}-")
              raise BuildError.new(kind: :asset, file: source, message: "asset changed during the build",
                                   help: "build again to include the current file")
            end
          end
          File.write(File.join(stage, "manifest.json"), JSON.pretty_generate(manifest) + "\n")
          File.write(File.join(stage, "suada.css"), rendered.css)
          FileUtils.cp(%w[viewer.js motion.js].map { |f| File.join(ASSETS, f) }, stage)
          File.binwrite(File.join(stage, "read.html"), Static.reader(rendered, base_url:)) if reader
          unless rendered.step_names.empty?
            File.write(File.join(stage, "steps.json"), JSON.generate(rendered.step_names))
          end
          if cover
            require_relative "../browser_output"
            cover = BrowserOutput.cover(rendered, stage, path.join("og.png").to_s)
          end
          File.binwrite(File.join(stage, "index.html"), Static.index(rendered, cover:, reader:, base_url:))
          install(stage, path, record && rendered.purpose == "public" ? rendered : nil)
        end
        Result.new(path, rendered.slides.size)
      rescue SystemCallError => e
        raise BuildError.new(kind: :asset, message: Hint.system(e), file: path.to_s, help: "choose a writable output directory")
      end

      def self.install(stage, path, record)
        if path.symlink? || (path.exist? && !path.directory?)
          raise UsageError, "output must be a directory: #{path}"
        end
        FileUtils.mkdir_p(path)
        OutputLock.synchronize(path.to_s) do
          receipt = BuildRecord.new(record, path.to_s) if record
          receipt&.prepare(stage)
          replace_files(stage, path, receipt)
        end
      end

      def self.replace_files(stage, path, receipt)
        previous = path.join("manifest.json")
        prior = JSON.parse(previous.read) if previous.file? && !previous.symlink?
        owned = prior.is_a?(Hash) && prior["generator"] == "suada"
        generated = generated_names(stage, path, owned)
        collisions = generated.select { |name| path.join(name).exist? || path.join(name).symlink? }
        check_ownership(path, collisions, (prior if owned))
        swap(stage, path, collisions, receipt)
      rescue JSON::ParserError
        raise UsageError, "output contains an invalid manifest: #{previous}"
      end

      def self.generated_names(stage, path, owned)
        generated = %w[slides assets manifest.json viewer.js motion.js index.html suada.css]
        outline = path.join("outline.html")
        if (outline.exist? || outline.symlink?) && !(owned && Static.generated?(outline.to_s))
          raise UsageError, "output contains an existing file: #{outline}"
        end
        generated << "outline.html"
        index = path.join("index.html")
        %w[read.html steps.json].each do |name|
          marker = name == "read.html" ? 'href="read.html"' : 'rel="suada-steps"'
          old = owned && Static.generated?(index.to_s) && index.read.include?(marker)
          next unless old || File.exist?(File.join(stage, name))
          file = path.join(name)
          if file.symlink? || (file.exist? && !(old && file.file?))
            raise UsageError, "output contains an existing file: #{file}"
          end
          generated << name
        end
        old_cover = owned && Static.generated?(index.to_s) && index.read.match?(%r{<meta property="og:image" content="(?:https?://[^"]+/)?og\.png">})
        if old_cover || File.exist?(File.join(stage, "og.png"))
          image = path.join("og.png")
          if (image.exist? || image.symlink?) && !(old_cover && image.file? && !image.symlink?)
            raise UsageError, "output contains an existing file: #{image}"
          end
          generated << "og.png"
        end
        generated
      end

      def self.check_ownership(path, collisions, manifest)
        unowned = if !manifest
                    collisions
                  elsif ![2, 3].include?(manifest["version"])
                    collisions & ["motion.js"]
                  else
                    [] #: Array[String]
                  end
        raise UsageError, "output contains existing files: #{unowned.join(', ')}" unless unowned.empty?
        return unless manifest

        entries = manifest["slides"] #: Object
        old_slides = Array(entries).filter_map do |entry|
          src = entry["src"] if entry.is_a?(Hash)
          src if src.is_a?(String)
        end
        { "slides" => ->(f) { old_slides.include?("slides/#{f}") },
          "assets" => ->(f) { /\A[0-9a-f]{16}-.+\z/.match?(f) } }.each do |folder, generated_name|
          dir = path.join(folder)
          next unless dir.directory? && !dir.symlink?

          extra = dir.children.find { |child| !child.file? || !generated_name.call(child.basename.to_s) }
          raise UsageError, "output contains an unrecognized file: #{extra}" if extra
        end
      end

      def self.swap(stage, path, collisions, receipt)
        Dir.mktmpdir(".suada-previous-", path.dirname) do |backup|
          moved = [] #: Array[String]
          installed = [] #: Array[String]
          begin
            collisions.each do |name|
              File.rename(path.join(name), File.join(backup, name))
              moved << name
            end
            Dir.children(stage).sort.each do |name|
              File.rename(File.join(stage, name), path.join(name))
              installed << name
            end
            receipt&.save
          rescue SystemCallError
            installed.each { |name| File.rename(path.join(name), File.join(stage, name)) }
            moved.each { |name| File.rename(File.join(backup, name), path.join(name)) }
            raise
          end
        end
      end
      private_class_method :install, :replace_files, :generated_names, :check_ownership, :swap
    end
  end
end
