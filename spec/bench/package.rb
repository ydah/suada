# frozen_string_literal: true

require "bundler"
require "digest"
require "fileutils"
require "json"
require "open3"
require "rubygems/package"
require "tmpdir"

abort "usage: bundle exec ruby spec/bench/package.rb PATH_TO_GEM" unless ARGV.one?
package = File.realpath(ARGV.fetch(0))
spec = Gem::Package.new(package).spec
abort "expected a Suada gem" unless spec.name == "suada"
browser = ENV["SUADA_BROWSER_TEST"] == "1"
dependencies = Gem.loaded_specs.values.filter_map do |dependency|
  file = dependency.cache_file
  file if dependency.name != "suada" && File.file?(file)
end

puts "#{spec.full_name} SHA256 #{Digest::SHA256.file(package).hexdigest}"
Bundler.with_unbundled_env do
  Dir.mktmpdir("suada-package-") do |root|
    home = File.join(root, "gems")
    env = {"HOME" => root, "GEM_HOME" => home, "GEM_PATH" => home, "GEM_SPEC_CACHE" => File.join(root, "cache"),
           "RUBYLIB" => nil, "RUBYOPT" => nil, "BUNDLE_GEMFILE" => nil}
    run = lambda do |*args|
      stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, *args, chdir: root)
      abort "#{args.first} failed (#{status.exitstatus})\n#{stdout}\n#{stderr}" unless status.success?
      stdout
    end
    dependencies.each { |file| File.symlink(file, File.join(root, File.basename(file))) }
    install = ["-S", "gem", "install", "--local", "--no-document", "--install-dir", home]
    run.call(*install, package)
    exe = File.join(home, "bin", "suada")
    abort "wrong installed version" unless run.call(exe, "version").strip == spec.version.to_s
    sample = File.join(home, "gems", spec.full_name, "lib", "suada", "examples")
    FileUtils.cp_r(sample, File.join(root, "talk"))

    run.call(exe, "trace", "talk/expr.json", "--key", "parse", "-o", "generated.md")
    abort "sample trace drift" unless FileUtils.compare_file(File.join(root, "generated.md"), File.join(sample, "parse.md"))
    puts "Core install and sample trace passed"
    path = "talk/deck.md"
    {"stage" => %w[intro parse walk detail close], "web" => %w[intro parse close]}.each do |edition, keys|
      run.call(exe, "build", path, "--edition", edition, "--reader", "-o", edition)
      dir = File.join(root, edition)
      manifest = JSON.parse(File.read(File.join(dir, "manifest.json")))
      abort "wrong #{edition} selection" unless manifest.fetch("slides").map { |s| s.fetch("key") } == keys
      abort "reader missing" unless File.file?(File.join(dir, "read.html"))
      abort "unexpected private data" if File.exist?(File.join(dir, "notes.json")) || File.exist?(File.join(dir, ".suada"))
      puts "#{edition} keys: #{keys.join(' ')}"
    end
    run.call(exe, "build", path, "--edition", "stage", "--single-file", "backup.html")
    puts run.call("-e", <<~'CHECK')
      require "suada"
      require "suada/stage_session"
      gem_path = Gem.loaded_specs.fetch("suada").full_gem_path
      abort "source checkout leaked into the test" unless File.realpath(gem_path).start_with?(File.realpath(ENV.fetch("GEM_HOME")) + "/")
      deck = Suada.compile("talk/deck.md", edition: "stage")
      session = Suada::StageSession.new(deck, record_run: true, recoverable: true)
      sequence = 0
      send_action = lambda do |intent, **params|
        state = session.snapshot
        request = state.slice("version", "sessionId", "epoch").merge("commandId" => (sequence += 1).to_s,
          "intent" => intent, "baseRevision" => state.fetch("revision"), **params.transform_keys(&:to_s))
        session.command(request)
      end
      send_action.call("start")
      send_action.call("jump", key: "parse", step: 4)
      send_action.call("detour", key: "detail")
      position = send_action.call("return")
      abort "detour failed" unless position.values_at("key", "step") == ["parse", 4]
      session = Suada::StageSession.new(deck, resume: position.fetch("sessionId"))
      restored = session.snapshot
      abort "unsafe recovery" unless restored.values_at("key", "step", "blackout", "running") == ["parse", 4, true, false]
      send_action.call("project")
      send_action.call("route", route: "short")
      3.times { send_action.call("next") }
      abort "short route missed conclusion" unless session.snapshot.fetch("key") == "close"
      send_action.call("stop")
      puts "Detour, paused blackout recovery at parse/4 and short route to close passed"
    CHECK
    marker = run.call(exe, "publish", path, "--edition", "web", "--dir", "web", "--", RbConfig.ruby, "-e", 'puts "local-only"')
    abort "publish delegation missing" unless marker.lines.map(&:strip).include?("local-only")
    puts "Verified public inventory and local-only publish delegation"
    unless browser
      puts "Chrome skipped. Set SUADA_BROWSER_TEST=1 for offline playback checks."
      next
    end

    run.call(*install, "ferrum")
    %w[stage web].each do |edition|
      report = "#{edition}.json"
      run.call(exe, "preflight", path, "--edition", edition, "--offline", "--screen", "1280x720", "--report", report)
      visits = JSON.parse(File.read(File.join(root, report))).fetch("offline")
      manifest = JSON.parse(File.read(File.join(root, edition, "manifest.json")))
      expected = manifest.fetch("slides").flat_map { |s| (1..s.fetch("steps")).map { |step| [s.fetch("key"), step] } }
      %w[http file].each do |format|
        actual = visits.select { |v| v["format"] == format && v["status"] == "pass" }.map { |v| v.values_at("key", "step") }
        abort "incomplete #{format} playback" unless actual == expected
      end
      puts "#{edition}: all #{expected.size} states passed offline over HTTP and file"
    end
  end
end
