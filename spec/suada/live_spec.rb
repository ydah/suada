# frozen_string_literal: true

require "tmpdir"
require "timeout"
require "suada/errors"
require "suada/watcher"
require "suada/server"

RSpec.describe Suada::Watcher do
  it "detects equal-length saves with identical timestamps and additions to watched directories" do
    Dir.mktmpdir do |dir|
      file = File.join(dir, "deck.md")
      File.write(file, "one")
      stamp = File.mtime(file)
      first = described_class.fingerprint([file, dir])
      File.write(file, "two")
      File.utime(stamp, stamp, file)
      second = described_class.fingerprint([file, dir])
      expect(second).not_to eq(first)
      File.write(File.join(dir, "new.css"), "p {}")
      expect(described_class.fingerprint([file, dir])).not_to eq(second)
    end
  end

  it "does not reload an unchanged deck when it discovers its initial inputs" do
    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      css = File.join(dir, "theme.css")
      File.write(deck, "# First")
      File.write(css, "p {}")
      allow(Time).to receive(:now).and_return(File.ctime(css) + 1)
      builds = 0
      polls = 0
      allow(described_class).to receive(:sleep) do
        polls += 1
        throw :finished if polls == 3
      end
      catch(:finished) do
        described_class.watch(deck) do
          builds += 1
          [deck, css]
        end
      end
      expect(builds).to eq(1)
    end
  end

  it "hashes unchanged files once and rehashes a same-size edit with a restored mtime" do
    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      File.write(deck, "one")
      stamp = File.mtime(deck)
      allow(Digest::SHA256).to receive(:file).with(deck).and_call_original
      polls = 0
      allow(described_class).to receive(:sleep) do
        polls += 1
        if polls == 3
          File.write(deck, "two")
          File.utime(stamp, stamp, deck)
        end
        throw :finished if polls == 5
      end
      contents = []
      catch(:finished) do
        described_class.watch(deck) do
          contents << File.read(deck)
          [deck]
        end
      end
      expect(contents).to eq(%w[one two])
      expect(Digest::SHA256).to have_received(:file).with(deck).twice
    end
  end

  it "replaces the watched input set after each build" do
    Dir.mktmpdir do |dir|
      deck = File.join(dir, "deck.md")
      image = File.join(dir, "image.png")
      File.write(deck, "first")
      File.write(image, "one")
      # A plain write empties the file first, and the watcher could read it at that moment.
      replace = lambda do |file, text|
        File.write("#{file}~", text)
        File.rename("#{file}~", file)
      end
      builds = Queue.new
      watch = Thread.new do
        described_class.watch(deck, interval: 0.01) do
          body = File.read(deck)
          builds << [body, File.read(image)]
          body == "first" ? [deck] : [deck, image]
        end
      end
      begin
        Timeout.timeout(3) do
          expect(builds.pop).to eq(%w[first one])
          replace.call(deck, "second")
          expect(builds.pop).to eq(%w[second one])
          replace.call(image, "two")
          observed = builds.pop
          observed = builds.pop while observed == %w[second one]
          expect(observed).to eq(%w[second two])
        end
      ensure
        watch.kill.join
      end
    end
  end
end

RSpec.describe Suada::Server::Log do
  it "leaves out dropped connections and the missing favicon, and prints every other error" do
    output = StringIO.new
    log = described_class.new(output, WEBrick::Log::WARN)
    log.error(Errno::ECONNRESET.new)
    log.error(Errno::EINVAL.new("getpeername(2)"))
    log.error("'/favicon.ico' not found.")
    expect(output.string).to be_empty
    [Errno::EINVAL.new("read"), RuntimeError.new("broken")].each { |error| log.error(error.tap { it.set_backtrace([]) }) }
    log.error("'/missing.png' not found.")
    expect(output.string).to include("Errno::EINVAL", "broken", "missing.png")
  end
end

RSpec.describe Suada::Server::PreviewState do
  it "keeps the last good generation while notifying waiting clients of an error and recovery" do
    state = described_class.new
    state.success(1)
    good = state.status
    expect(state.wait(1, good.fetch(:revision), 0)).to be_nil
    state.failure("bad deck")
    expect(state.wait(1, good.fetch(:revision), 0)).to include(gen: 1, error: "bad deck")
    state.success(2)
    expect(state.wait(1, nil, 0)).to include(gen: 2, error: nil)
  end
end

RSpec.describe Suada::Server do
  it "refuses symlinks for its cache without writing through them" do
    Dir.mktmpdir do |dir|
      target = File.join(dir, "target")
      Dir.mkdir(target)
      File.symlink(target, File.join(dir, ".suada"))
      File.write(File.join(dir, "deck.md"), "# A\n")
      expect {
        described_class.run(File.join(dir, "deck.md"), mode: :preview, open_browser: false)
      }.to raise_error(Suada::UsageError, /symbolic link/)
      expect(Dir.children(target)).to be_empty
    end
  end
end
