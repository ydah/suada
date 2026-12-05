# frozen_string_literal: true

require "json"
require "tmpdir"

RSpec.describe "the structured deck model" do
  it "exposes stable source spans, private notes, and a transition plan" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, <<~MARKDOWN)
        ---
        notes: step
        ---
        # [Title]{k=title}

        <!-- opening note -->

        [Origin]{k=origin}

        +++

        # [Title]{k=title}

        [Result]{k=result from=origin in=rise delay=20}

        <!-- explain the result -->
      MARKDOWN

      model = Suada.model(path)
      data = JSON.parse(model.to_json)
      slide = data.fetch("slides").fetch(0)
      step = slide.fetch("steps").fetch(1)
      expect(data.fetch("version")).to eq("suada.model/1")
      expect(slide.fetch("notes")).to eq("opening note")
      expect(step.fetch("notes")).to eq("explain the result")
      expect(step.fetch("span")).to include("file" => path, "line" => 12)
      expect(step.fetch("slots").fetch("body").first.fetch("text").strip).to eq("Result")
      expect(step.fetch("plan")).to include(
        "persist" => include("title"),
        "exit" => include("origin"),
        "enter" => include({ "key" => "result", "in" => "rise", "delay" => 20 }),
        "derive" => include({ "key" => "result", "from" => "origin", "fromStep" => 1 })
      )
    end
  end
end
