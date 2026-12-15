export default function install(api) {
  const pending = new Set();
  api.on("mount", ({root}) => {
    for (const cancel of pending) cancel();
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
      let active;
      if (block.dataset.rubyRecorded !== undefined) {
        const recorded = document.createElement("button");
        const reset = document.createElement("button");
        recorded.type = reset.type = "button";
        recorded.textContent = "Show recording";
        reset.textContent = "Reset";
        button.after(recorded, reset);
        recorded.onclick = () => {
          active?.abort();
          output.textContent = "Recorded result: " + block.dataset.rubyRecorded;
        };
        reset.onclick = () => {
          active?.abort();
          output.textContent = "";
        };
      }
      button.onclick = async () => {
        button.disabled = true;
        const request = active = new AbortController();
        const cancel = () => request.abort();
        pending.add(cancel);
        const {signal} = request;
        output.textContent = "";
        let worker, workerURL, timer;
        try {
          const read = async path => {
            const response = await fetch(api.asset(path), {signal});
            if (!response.ok) throw Error("Cannot read Ruby WASM runtime");
            return response.arrayBuffer();
          };
          const [wasm, script] = await Promise.all([read(rubyWasm), read(rubyWorker)]);
          signal.throwIfAborted();
          workerURL = URL.createObjectURL(new Blob([script], {type: "text/javascript"}));
          worker = new Worker(workerURL);
          output.textContent = await new Promise((resolve, reject) => {
            signal.addEventListener("abort", () => reject(signal.reason), {once: true});
            timer = setTimeout(() => reject(Error("Ruby execution timed out")), 5000);
            worker.onmessage = event => resolve(String(event.data));
            worker.onerror = event => reject(Error(event.message));
            worker.postMessage({wasm, source: rubySource}, [wasm]);
          });
        } catch (error) { if (!signal.aborted) output.textContent = String(error); }
        finally {
          pending.delete(cancel);
          active = undefined;
          clearTimeout(timer);
          worker?.terminate();
          if (workerURL) URL.revokeObjectURL(workerURL);
          button.disabled = false;
        }
      };
    }
  });
}
