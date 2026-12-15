# frozen_string_literal: true

require "suada/cli"

RSpec.describe "Edition compilation" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      @path = File.join(dir, "deck.md")
      @config = File.join(dir, "suada.yml")
      @out = File.join(dir, "dist")
      File.write(File.join(dir, "private.png"), "image")
      File.write(@path, <<~MD)
        <!-- {"key":"a"} -->
        # A
        <!-- 秘密 -->
        +++
        # Second

        ---

        <!-- {"key":"b","skip":true} -->
        # Private
        ![Private](private.png)

        ---

        <!-- {"key":"d","draft":true} -->
        # Draft

        ---

        <!-- {"key":"c"} -->
        # C
        +++
        # 日本語
        <!-- 手元だけ -->
        +++
        # Last
      MD
      File.write(@config, <<~YAML)
        editions:
          web:
            purpose: public
            include: [a, c]
            keyframes: {c: [2, 3]}
          stage:
            purpose: stage
            include: [a, b, c]
            routes:
              main:
                slides: [a, c]
                budget: {a: 3m, c: 2m}
      YAML
      example.run
    end
  end

  it "preserves the 1.0 defaults" do
    deck = Suada.compile(@path)
    expect(deck.slides.map(&:key)).to eq(%w[a b c])
    expect(deck.slides.reject { |s| s.settings[:skip] }.sum { |s| s.steps.size }).to eq(5)
    expect(Suada::BrowserOutput.selected_steps(deck, "last").size).to eq(3)
    expect(Suada::BrowserOutput.selected_steps(deck, "all").size).to eq(6)
    expect(deck.assets.size).to eq(1)
    expect(deck.slides.first.notes).to eq("秘密")
    expect(Suada::Emitter::Static.outline(deck)).not_to include("秘密")
  end
end
