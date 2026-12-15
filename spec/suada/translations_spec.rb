# frozen_string_literal: true

require "tmpdir"
require "suada/cli"

RSpec.describe "suada translations" do
  it "compares named states and retains the previous review until explicitly updated" do
    Dir.mktmpdir do |dir|
      origin = File.join(dir, "ja.md")
      target = File.join(dir, "en.md")
      File.write(origin, "<!-- {\"key\":\"parse\",\"first_step\":\"start\"} -->\n# 解析\n\n+++ {carry name=end}\n\n完了\n")
      File.write(target, "<!-- {\"key\":\"parse\",\"first_step\":\"start\"} -->\n# Parsing\n")
      args = ["translations", origin, "--target", target]
      expect { expect(Suada::CLI.start(args)).to eq(1) }.to output(/missing.*parse\/@end/m).to_stdout
      expect(File.read(target)).not_to include("完了")
      File.write(target, File.read(target) + "\n+++ {carry name=end}\n\nDone\n")
      expect { expect(Suada::CLI.start(args + ["--update"])).to eq(0) }.to output(/reviewed/).to_stdout
      lock = "#{target}.suada-translation.lock"
      snapshot = File.read(lock)
      expect(snapshot).not_to match(/解析|Parsing|Done|完了/)
      File.write(origin, File.read(origin).sub("完了", "終了"))
      expect { expect(Suada::CLI.start(args)).to eq(1) }.to output(/stale.*parse\/@end/m).to_stdout
      expect(File.read(lock)).to eq(snapshot)
      File.write(target, File.read(target).sub("Done", "Finished"))
      expect { expect(Suada::CLI.start(args + ["--update"])).to eq(0) }.to output(/reviewed/).to_stdout
      expect { expect(Suada::CLI.start(args)).to eq(0) }.to output(/reviewed/).to_stdout
    end
  end
end
