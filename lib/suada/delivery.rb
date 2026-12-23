# frozen_string_literal: true

module Suada
  module Delivery
    FORMATS = %w[html pdf png].freeze

    def self.summary(deck)
      deck.slides.map do |slide|
        doc = Nokogiri::HTML5.fragment(slide.html)
        urls = doc.css("[src],[poster],[data-poster]").flat_map { |n| [n["src"], n["poster"], n["data-poster"]].compact }.uniq
        { key: slide.key, title: slide.title, steps: slide.steps.size, text: doc.text,
          links: doc.css("a[href]").map { |a| a["href"] }.uniq, media: urls,
          bytes: slide.html.bytesize + urls.sum { |url| (file = deck.assets[URI.decode_uri_component(url)]) ? File.size(file) : 0 },
          digest: Digest::SHA256.hexdigest(slide.html) }
      end
    end

    def self.compare(left, right)
      a = summary(left).to_h { |s| [s.fetch(:key), s] }
      b = summary(right).to_h { |s| [s.fetch(:key), s] }
      { added: b.keys - a.keys, removed: a.keys - b.keys, changed: (a.keys & b.keys).reject { |key| a[key] == b[key] },
        left: a, right: b, assets: [assets(left), assets(right)] }
    end

    def self.frame(deck, address)
      key, dest = address.split("/", 2)
      number = dest&.start_with?("@") ? deck.step_names.dig(key, dest.delete_prefix("@")) : Integer(dest.to_s, 10, exception: false)
      slide = deck.slides.find { |s| s.key == key }
      raise UsageError, "Unknown step" unless slide && number && number.between?(1, slide.steps.size)
      [slide, slide.steps.fetch(number - 1)]
    end

    def self.step(frame)
      slide, step = frame
      key, number = slide.key, step.number
      doc = Nokogiri::HTML5.fragment(step.html)
      { key:, number:, text: doc.text, layout: step.layout,
        elements: doc.css("[data-k]").to_h { |el| [el["data-k"], { text: el.text, parent: el.ancestors.first&.text }] },
        digest: Digest::SHA256.hexdigest(step.html) }
    end

    def self.assets(deck)
      sizes = deck.assets.transform_values { |file| File.size(file) }
      { files: sizes, totalBytes: sizes.values.sum + deck.css.bytesize + deck.slides.sum { |slide| slide.html.bytesize } }
    end

    def self.credits(deck, path)
      values = path ? JSON.parse(Source.read(path).text) : {} #: Hash[String, String]
      unless values.is_a?(Hash) && values.values.all? { |text| text.is_a?(String) && !text.strip.empty? }
        raise UsageError, "--licenses expects a JSON object mapping local asset names to public credits"
      end
      root = File.join(File.dirname(File.expand_path(deck.path)), "")
      deck.assets.to_h { |name, source| [name, values[source.delete_prefix(root)]] }
    rescue JSON::ParserError
      raise UsageError, "invalid license JSON"
    end

    def self.bundle(deck, out, formats, licenses: nil)
      raise UsageError, "choose a public edition for export bundle" unless deck.purpose == "public"
      raise UsageError, "choose html,pdf,png" if formats.empty? || !(formats - FORMATS).empty?
      raise UsageError, "choose a new directory, existing output: #{out}" if File.exist?(out) || File.symlink?(out)
      attribution = credits(deck, licenses)
      parent = File.dirname(File.expand_path(out))
      FileUtils.mkdir_p(parent)
      Dir.mktmpdir(".suada-delivery-", parent) do |tmp|
        stage = File.join(tmp, "delivery")
        Dir.mkdir(stage)
        Emitter::Static.single_file(deck, File.join(stage, "talk.html"), reader: true) if formats.include?("html")
        BrowserOutput.pdf(deck, deck.path, File.join(stage, "talk.pdf")) if formats.include?("pdf")
        BrowserOutput.images(deck, deck.path, File.join(stage, "images"), steps: "last", format: "png") if formats.include?("png")
        files = Dir.glob("**/*", File::FNM_DOTMATCH, base: stage).select { |file| File.file?(File.join(stage, file)) }
        sizes = files.to_h { |file| [file, File.size(File.join(stage, file))] }
        metadata = { edition: deck.edition, formats:, files: sizes, totalBytes: sizes.values.sum,
                     pages: deck.slides.map { |s| { key: s.key, step: s.steps.size } },
                     fonts: deck.css.scan(/\bfont(?:-family)?\s*:\s*[^;{}]+/i).uniq, licenses: attribution }
        File.write(File.join(stage, "contents.json"), JSON.pretty_generate(metadata))
        File.rename(stage, out)
      end
    rescue SystemCallError => e
      raise BuildError.new(kind: :asset, message: Hint.system(e), file: out, help: "choose a writable new output directory")
    end
  end
end
