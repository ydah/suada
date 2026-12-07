# frozen_string_literal: true

require "json"

request = JSON.parse($stdin.read)
prompts = JSON.parse(File.read(File.join(__dir__, "prompts.json")))
id = prompts.key(request.fetch("prompt")) or abort "unknown parser repair prompt"
folder = File.join(__dir__, id)
source = File.read(File.join(folder, "before.md"))

case request.fetch("phase")
when "generate"
  print source
when "repair"
  abort "expected the saved deck and checker diagnostics" unless request.fetch("deck") == source && !request.fetch("diagnostics").empty?
  print File.read(File.join(folder, "after.md"))
else
  abort "unknown phase"
end
