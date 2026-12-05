// ruby.wasm's reactor ABI. The guest sees stdout, stderr, time and random bytes.
async function runRuby(module, source) {
  let guest;
  const output = [];
  let size = 0;
  const memory = () => new DataView(guest.memory.buffer);
  const bytes = () => new Uint8Array(guest.memory.buffer);
  const wasi = {
    environ_sizes_get(count, length) { memory().setUint32(count, 0, true); memory().setUint32(length, 0, true); return 0; },
    environ_get() { return 0; },
    clock_time_get(_id, _precision, out) { memory().setBigUint64(out, BigInt(Date.now()) * 1000000n, true); return 0; },
    random_get(ptr, length) { crypto.getRandomValues(bytes().subarray(ptr, ptr + length)); return 0; },
    fd_write(fd, vectors, count, result) {
      if (fd !== 1 && fd !== 2) return 8;
      let written = 0;
      for (let i = 0; i < count; i++) {
        const ptr = memory().getUint32(vectors + i * 8, true);
        const len = memory().getUint32(vectors + i * 8 + 4, true);
        if ((size += len) > 65536) throw Error("Ruby output exceeds 64 KiB");
        output.push(bytes().slice(ptr, ptr + len));
        written += len;
      }
      memory().setUint32(result, written, true);
      return 0;
    },
    fd_prestat_get() { return 8; },
    fd_fdstat_get(fd, ptr) {
      if (fd > 2) return 8;
      bytes().fill(0, ptr, ptr + 24);
      bytes()[ptr] = 2;
      return 0;
    }
  };
  const imports = Object.create(null);
  for (const {module: ns, name, kind} of WebAssembly.Module.imports(module)) {
    if (kind !== "function") throw Error("Unsupported Ruby WASM import");
    const table = imports[ns] ||= Object.create(null);
    if (ns === "wasi_snapshot_preview1") table[name] = Object.hasOwn(wasi, name) ? wasi[name] : () => 76;
    else if (ns === "canonical_abi" && ["resource_new_rb-abi-value", "resource_get_rb-abi-value"].includes(name)) table[name] = value => value;
    else table[name] = () => { throw Error("Ruby cannot access a host JavaScript object"); };
  }
  guest = (await WebAssembly.instantiate(module, imports)).exports;
  const init = guest["ruby-init: func(args: list<string>) -> ()"];
  const evaluate = guest["rb-eval-string-protect: func(str: string) -> tuple<handle<rb-abi-value>, s32>"];
  if (!init || !evaluate) throw Error("Expected a ruby.wasm reactor with the legacy C ABI");
  guest._initialize();
  function allocate(text) {
    const input = new TextEncoder().encode(text + "\0");
    const ptr = guest.cabi_realloc(0, 0, 1, input.length);
    bytes().set(input, ptr);
    return [ptr, input.length];
  }
  const args = ["ruby.wasm", "-EUTF-8", "-e_=0"];
  const argv = guest.cabi_realloc(0, 0, 4, args.length * 8);
  args.forEach((arg, i) => {
    const [ptr, len] = allocate(arg);
    memory().setUint32(argv + i * 8, ptr, true);
    memory().setUint32(argv + i * 8 + 4, len, true);
  });
  init(argv, args.length);
  output.length = 0;
  size = 0;
  const result = evaluate(...allocate("$stdout.sync = true; $stderr.sync = true\n" + source));
  if (memory().getInt32(result + 4, true) !== 0) throw Error("Ruby raised an exception");
  const decoder = new TextDecoder();
  return output.map(chunk => decoder.decode(chunk, {stream: true})).join("") + decoder.decode();
}

self.onmessage = async ({data}) => {
  try { self.postMessage(await runRuby(await WebAssembly.compile(data.wasm), data.source)); }
  catch (error) { self.postMessage(String(error)); }
};
