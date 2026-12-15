# frozen_string_literal: true

Suada.plugin "ruby-wasm" do |plugin|
  plugin.supports(*Suada::Plugins::STANDARD)
  path = ENV.fetch("SUADA_RUBY_WASM", "")
  raise ArgumentError, "set SUADA_RUBY_WASM to an installed ruby.wasm reactor" unless File.file?(path) && File.binread(path, 4) == "\0asm"

  wasm = plugin.asset(File.realpath(path), public: true)
  worker = plugin.asset(File.join(__dir__ || raise, "ruby-worker.js"), public: true)
  plugin.runtime("ruby-run.js")
  plugin.fence "ruby" do |code, _ctx|
    attrs = code.attrs
    attrs = attrs.merge(ruby_wasm: wasm, ruby_worker: worker) if attrs[:run]
    Suada::Fragment::Code.new(code.line, "ruby", code.source, attrs)
  end
end
