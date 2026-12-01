# frozen_string_literal: true

require "digest"

module Suada
  module Watcher
    module_function

    def fingerprint(paths)
      paths.to_h do |path|
        value = if File.directory?(path)
                  Dir.children(path).sort
                else
                  [File.size(path), Digest::SHA256.file(path).hexdigest]
                end
        [path, value]
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::EACCES
        [path, nil]
      end
    end

    def watch(path, interval: 0.3, on_error: nil)
      inputs = [File.expand_path(path)]
      previous = nil
      last_error = nil
      retry_at = nil
      loop do
        before = fingerprint(inputs)
        if before != previous || (retry_at && Process.clock_gettime(Process::CLOCK_MONOTONIC) >= retry_at)
          begin
            started = Time.now
            result = yield
            inputs = ([File.expand_path(path)] + Array(result.respond_to?(:inputs) ? result.inputs : result)).uniq
            # Preserve the pre-build stamp so edits during compilation trigger another build.
            discovered = inputs - before.keys
            previous = before.slice(*inputs).merge(fingerprint(discovered))
            discovered.each do |file|
              # Recheck a newly discovered input if it changed while it was being read.
              previous.delete(file) if File.exist?(file) && File.stat(file).ctime >= started
            rescue Errno::ENOENT, Errno::ENOTDIR
              previous.delete(file)
            end
            last_error = nil
            retry_at = nil
          rescue BuildError => e
            message = Diagnostics.format(e, color: false, base_dir: Dir.pwd)
            if message != last_error
              on_error ? on_error.call(message) : warn(message)
            end
            inputs |= [File.dirname(File.expand_path(path)), e.file].compact
            previous = fingerprint(inputs).merge(before.slice(*inputs))
            # A failed parse can reference a new dependency outside the last known inputs.
            retry_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
            last_error = message
          end
        end
        sleep interval
      end
    end
  end
end
