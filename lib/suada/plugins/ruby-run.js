export default function install(api) {
  api.on("mount", ({root}) => {
    for (const block of root.querySelectorAll("[data-ruby-wasm]")) {
      if (block.dataset.rubyMounted) continue;
      const {rubyWasm, rubyWorker, rubySource} = block.dataset;
      if (!/^assets\/[a-f0-9]{16}-[a-zA-Z0-9][\w.-]*$/.test(rubyWasm) ||
          !/^assets\/[a-f0-9]{16}-ruby-worker\.js$/.test(rubyWorker)) continue;
      block.dataset.rubyMounted = "true";
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = "Run Ruby";
      let output = block.closest("section").querySelector("output.slot-output");
      if (!output) {
        output = document.createElement("output");
        output.className = "slot-output";
        output.setAttribute("aria-live", "polite");
        block.after(output);
      }
      block.after(button);
      button.onclick = async () => {
        button.disabled = true;
        let worker, workerURL, timer;
        try {
          const read = async path => {
            const response = await fetch(api.asset(path));
            if (!response.ok) throw Error("Cannot read Ruby WASM runtime");
            return response.arrayBuffer();
          };
          const [wasm, script] = await Promise.all([read(rubyWasm), read(rubyWorker)]);
          workerURL = URL.createObjectURL(new Blob([script], {type: "text/javascript"}));
          worker = new Worker(workerURL);
          output.textContent = await new Promise((resolve, reject) => {
            timer = setTimeout(() => reject(Error("Ruby execution timed out")), 5000);
            worker.onmessage = event => resolve(String(event.data));
            worker.onerror = event => reject(Error(event.message));
            worker.postMessage({wasm, source: rubySource}, [wasm]);
          });
        } catch (error) { output.textContent = String(error); }
        finally {
          clearTimeout(timer);
          worker?.terminate();
          if (workerURL) URL.revokeObjectURL(workerURL);
          button.disabled = false;
        }
      };
    }
  });
}
