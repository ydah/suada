# frozen_string_literal: true

require "tmpdir"
require "digest"
require "open3"
require "suada/cli"
require "suada/video_export"

RSpec.describe Suada::VideoExport do
  it "encodes the same timeline into byte-identical videos" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    skip "install ffmpeg for video tests" unless system("ffmpeg", "-version", out: File::NULL, err: File::NULL)

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "# [First]{k=title}\n\n+++\n\n# [Second]{k=title}\n")
      deck = Suada.compile(path)
      outputs = %w[first second].map do |name|
        target = File.join(dir, "#{name}.mp4")
        described_class.write(deck, path, target, fps: 6, hold: 0.2)
        expect(File.binread(target, 8)).to end_with("ftyp")
        Digest::SHA256.file(target).hexdigest
      end
      expect(outputs.uniq.size).to eq(1)
    end
  end

  it "captures a still slide once but keeps capturing a slide that moves" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css/move.css"), "@keyframes spin { to { rotate: 1turn } } .suada-mark { animation: spin 1s infinite linear }")
      images = ["# Still\n", "# [Moving]{mark=a}\n"].map do |text|
        File.write(path, "---\ntheme: light\n---\n#{text}")
        frames = []
        described_class.send(:capture, Suada.compile(path), path, 10, 0.5, nil) { |frame| frames << frame }
        expect(frames.size).to eq(5)
        frames.map(&:object_id).uniq.size
      end
      expect(images).to eq([1, 5])
    end
  end

  it "exports chosen slides as a GIF that keeps flat colors flat" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    skip "install ffmpeg for video tests" unless system("ffmpeg", "-version", out: File::NULL, err: File::NULL)

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      target = File.join(dir, "clip.gif")
      Dir.mkdir(File.join(dir, "css"))
      File.write(path, "---\ncanvas: 320x180\n---\n# First\n\n---\n\n# Second\n\n---\n\n# Third\n")
      File.write(File.join(dir, "css/video.css"), ".suada-slide {background: #fbfaf5}")
      expect(Suada::CLI.start(%W[export video #{path} --slides 2-3 --fps 10 --hold 0.3s -o #{target}])).to eq(0)
      pixels, status = Open3.capture2("ffmpeg", "-v", "error", "-i", target, "-vf", "crop=100:60:200:100",
                                     "-pix_fmt", "rgb24", "-f", "rawvideo", "-", binmode: true)
      expect(status).to be_success
      expect(pixels.bytesize).to eq(6 * 100 * 60 * 3)
      expect(pixels.bytes.each_slice(3).uniq.size).to eq(1)
      expect(Suada::CLI.start(%W[export video #{path} --slides 1 --scale 2 --fps 10 --hold 0.1s -o #{target}])).to eq(0)
      expect(File.binread(target, 10).unpack("a6vv")).to eq(["GIF89a", 640, 360])
      expect { expect(Suada::CLI.start(%W[export video #{path} --slides 2 --run #{'0' * 32} -o #{target}])).to eq(2) }.to output(/not both/).to_stderr
    end
  end

  it "tags the colors so that players show the ones on the slide" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    skip "install ffmpeg for video tests" unless %w[ffmpeg ffprobe].all? { |tool| system(tool, "-version", out: File::NULL, err: File::NULL) }

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "---\ncanvas: 321x181\n---\n# First\n")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css/video.css"), ".suada-slide {background: #e02020}")
      %w[mp4 webm].each do |extension|
        target = File.join(dir, "talk.#{extension}")
        described_class.write(Suada.compile(path), path, target, fps: 6, hold: 0.2)
        tags, = Open3.capture2("ffprobe", "-v", "error", "-show_entries", "stream=pix_fmt,color_range,color_space,color_transfer,color_primaries", "-of", "csv=p=0", target)
        expect(tags.strip).to eq("yuv420p,tv,bt709,iec61966-2-1,bt709")
        pixel, = Open3.capture2("ffmpeg", "-v", "error", "-i", target, "-frames:v", "1", "-vf", "crop=2:2:200:100,scale=1:1", "-pix_fmt", "rgb24", "-f", "rawvideo", "-", binmode: true)
        pixel.bytes.zip([224, 32, 32]).each { |actual, expected| expect(actual).to be_within(4).of(expected) }
      end
    end
  end

  it "uses the automatic delay for the preceding step" do
    skip "set SUADA_BROWSER_TEST=1 to launch Chrome" unless ENV["SUADA_BROWSER_TEST"] == "1"
    skip "install ffmpeg for video tests" unless system("ffmpeg", "-version", out: File::NULL, err: File::NULL)

    Dir.mktmpdir do |dir|
      path = File.join(dir, "deck.md")
      File.write(path, "---\ncanvas: 320x180\n---\n# First\n\n+++ {auto=600 transition=cut}\n\n# Second\n")
      Dir.mkdir(File.join(dir, "css"))
      File.write(File.join(dir, "css/video.css"), ".suada-slide {background: red} [data-step='2'] {background: blue}")
      target = File.join(dir, "talk.mp4")
      described_class.write(Suada.compile(path), path, target, fps: 6, hold: 0.2)
      pixels, status = Open3.capture2("ffmpeg", "-v", "error", "-i", target, "-vf", "crop=16:16:0:0,scale=1:1",
                                     "-pix_fmt", "rgb24", "-f", "rawvideo", "-", binmode: true)
      expect(status).to be_success
      colors = pixels.bytes.each_slice(3).map { |red, _, blue| red > blue ? :red : :blue }
      expect(colors).to eq(%i[red red red red blue blue])
    end
  end
end
