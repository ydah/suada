# frozen_string_literal: true

require "tmpdir"
require "suada"

RSpec.describe "motion identities" do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  def compile(source)
    file = File.join(@dir, "deck.md")
    File.write(file, source)
    Suada.compile(file)
  end

  def sections(source)
    compile(source).slides.flat_map { |s| Nokogiri::HTML5.fragment(s.html).css("section").to_a }
  end

  it "retains stable keys for unchanged list items and distinguishes repeated text" do
    md = "# Title\n\n- Same\n- Same\n- End\n\n+++\n\n# Title\n\n- Start\n- Same\n- Same\n- End"
    a, b = sections(md).map { |s| s.css("li").map { |li| li["data-k"] } }
    expect(a).to all(match(/\A~/))
    expect(a.uniq).to eq(a)
    expect(b.drop(1)).to eq(a)
    expect(compile(md).slides).to eq(compile(md).slides)
  end

  it "moves loose and nested lists once per outer item" do
    root = sections("# Lists\n\n- First paragraph\n\n  Second paragraph\n\n  - Nested item\n\n- Last item").first
    items = root.css(".slot-body > ul > li")
    expect(items.size).to eq(2)
    expect(items.map { |li| li["data-k"] }).to all(start_with("~"))
    expect(items.flat_map { |li| li.xpath(".//*[@data-k]").to_a }).to be_empty
  end

  it "uses explicit identity inside an inline slot and traces derivation to an earlier step" do
    roots = sections("# [First]{k=seed}\n+++\n# Middle\n+++\n# [New]{from=seed}")
    expect(roots.first.at_css(".slot-title")["data-k"]).to be_nil
    derived = roots.last.at_css("[data-from=seed]")
    expect(derived["data-from-step"]).to eq("1")
    expect(derived["data-k"]).to start_with("~")
    expect(derived["data-suada-line"]).to be_nil
  end

  it "compares across slides only when the incoming transition morphs" do
    r = sections("# One\n\nSame\n\n---\n\n<!-- {\"transition\":\"morph\"} -->\n# Two\n\nSame\n\n---\n\n# Three\n\nSame")
    keys = r.map { |n| n.at_css("p")["data-k"] }
    expect(keys[1]).to eq(keys[0])
    expect(keys[2]).not_to eq(keys[1])
  end

  it "rejects missing derivations and duplicate explicit identities at their source" do
    expect { compile("# Hello\n+++\n# [X]{from=absent}") }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.line, e.step_number]).to eq([:motion, 3, 2])
    }
    expect { compile("# [X]{k=y}\n\n[Z]{k=y}") }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.line]).to eq([:motion, 3])
    }
  end

  it "checks layout keys before dispatch" do
    html = "<section>\n<slot name='title' accepts='inline' arity='1' data-k='x'></slot>\n</section>"
    expect { Suada::LayoutParser.parse(name: "demo", file: "demo.html", html:) }.to raise_error(Suada::BuildError) { |e|
      expect([e.kind, e.line]).to eq([:layout, 2])
    }
  end

  it "validates explicit element keys in scoped theme selectors" do
    Dir.mkdir(File.join(@dir, "css"))
    css = File.join(@dir, "css", "theme.css")
    File.write(css, "[data-slide-key=first] [data-k=word] {}")
    md = "# [First]{k=word}\n\n---\n\n# Second"
    expect(compile(md).keys).to eq("first" => ["word"], "second" => [])
    File.write(css, "[data-slide-key=second] [data-k=word] {}")
    expect { compile(md) }.to raise_error(Suada::BuildError, /unknown element key/)
    File.write(css, "[data-k='~1.2.3'] {}")
    expect { compile(md) }.to raise_error(Suada::BuildError, /automatic key/)
  end

  it "returns ordered longest common subsequences, including repeated characters" do
    random = Random.new(17)
    100.times do
      a, b = Array.new(2) { Array.new(random.rand(0..20)) { random.rand(4) } }
      lengths = Array.new(b.size + 1, 0)
      a.each do |left|
        prior = lengths.dup
        b.each_with_index { |right, i| lengths[i + 1] = left == right ? prior[i] + 1 : [lengths[i], prior[i + 1]].max }
      end
      pairs = Suada::Motion::Diff.pairs(a, b)
      expect(pairs.size).to eq(lengths.last)
      expect(pairs.map { |x, y| a[x] == b[y] }).to all(be(true))
      expect(pairs.each_cons(2).all? { |(x, y), (u, v)| x < u && y < v }).to be(true)
    end
  end
end
