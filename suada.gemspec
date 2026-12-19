# frozen_string_literal: true

require_relative "lib/suada/version"

Gem::Specification.new do |spec|
  spec.name = "suada"
  spec.version = Suada::VERSION
  spec.authors = ["ydah"]
  spec.email = ["t.yudai92@gmail.com"]
  spec.summary = "Markdown presentations with checked HTML layout slots"
  spec.description = "Build, preview and present Markdown slide decks with HTML layouts and CSS themes."
  spec.homepage = "https://github.com/ydah/suada"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.4"
  spec.metadata["documentation_uri"] = "https://ydah.github.io/suada/reference/"
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["rubygems_mfa_required"] = "true"
  spec.files = Dir["lib/**/*", "exe/*", "sig/**/*.rbs", "README.md", "LICENSE.txt", "docs/*.md", "docs/images/suada.svg", "llms.txt"].select { |f| File.file?(f) }.sort
  spec.bindir = "exe"
  spec.executables = ["suada"]
  spec.add_dependency "commonmarker", ">= 2.10", "< 4.0"
  spec.add_dependency "crass", "~> 1.0", ">= 1.0.8"
  spec.add_dependency "nokogiri", "~> 1.19"
  spec.add_dependency "rouge", "~> 5.1"
  spec.add_dependency "rqrcode_core", "~> 2.1"
  spec.add_dependency "webrick", "~> 1.9"
end
