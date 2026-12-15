# frozen_string_literal: true

require "ferrum"
require "uri"

browser = Ferrum::Browser.new(timeout: 15, browser_options: { "autoplay-policy" => "no-user-gesture-required" })
begin
  page = browser.create_page
  path = File.expand_path("index.html", __dir__ || raise).split("/").map { |part| URI.encode_uri_component(part) }.join("/")
  page.go_to("file://#{path}")
  status = page.evaluate(<<~JS)
    (async () => {
      const deadline = operation => new Promise((_, reject) => setTimeout(() => reject(new Error(operation)), 3500));
      const canvas = document.createElement("canvas"), ctx = canvas.getContext("2d");
      const input = canvas.captureStream(30);
      const recorder = new MediaRecorder(input);
      const data = new Promise(resolve => recorder.ondataavailable = event => resolve(event.data));
      recorder.start();
      for (let i = 0; i < 12; i++) {
        ctx.fillStyle = i % 2 ? "blue" : "yellow";
        ctx.fillRect(0,0,300,150);
        await new Promise(resolve => setTimeout(resolve, 50));
      }
      recorder.stop();
      const field = id => document.getElementById(id);
      const source = field("source");
      source.src = URL.createObjectURL(await data);
      await Promise.race([new Promise(resolve => source.oncanplay = resolve), deadline("loading source")]);
      for (const title of ["First", "Second", "Retake"]) {
        if (title === "Retake") field("section").selectedIndex = 1;
        field("title").value = title;
        source.currentTime = 0;
        await Promise.race([new Promise(resolve => source.onseeked = resolve), deadline("seeking " + title)]);
        await Promise.race([field("record").onclick(), deadline("recording " + title)]);
        if (field("status").textContent !== "Ready") return field("status").textContent;
      }
      await Promise.race([field("export").onclick(), deadline("export")]);
      return field("output").hidden ? field("status").textContent : field("timeline").textContent;
    })()
  JS
  abort "capture failed: #{status.inspect}" unless status.match?(/Retake.*Second/m) && !status.include?("First")
  puts status
ensure
  browser.quit
end
