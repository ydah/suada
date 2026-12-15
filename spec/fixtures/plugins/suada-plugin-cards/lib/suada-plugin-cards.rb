# frozen_string_literal: true

Suada.plugin "cards" do |plugin|
  plugin.supports("html", "single-file", "static", "reduced", "public", "cards")
  plugin.asset(File.join(__dir__, "private.txt"))
  plugin.asset(File.join(__dir__, "icon.txt"), public: true)
  plugin.trusted_html
  plugin.slot_type("card", accepts: :blocks) { |fragment| fragment.kind == :paragraph }
  plugin.directive("card") { |input, ctx| ctx.paragraph("#{input.attrs.fetch(:value)}: #{input.source.strip}") }
  plugin.fence("card") { |input, _ctx| input.source }
  plugin.transform { |model, _ctx| model.with(settings: model.settings.merge(cards: true)) }
  plugin.lint("cards-total") { |page, _ctx| [{ "message" => "#{page.evaluate("document.querySelectorAll('.suada-page').length")} card pages" }] }
  plugin.backend("cards") do |input, _ctx|
    File.write(input.fetch(:out), input.fetch(:model).to_json)
  end
  plugin.runtime("lib/cards.js", transitions: ["flip"])
end
