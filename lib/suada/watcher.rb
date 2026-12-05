# frozen_string_literal: true

require "digest"
require_relative "diagnostics"

module Suada
  module Watcher
    module_function

    def fingerprint(paths, cache: {})
      paths.to_h do |path|
        target = File.realpath(path)
        stat = File.stat(target)
        value = if stat.directory?
                  [target, *Dir.children(target).sort]
                else
                  stamp = [target, stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime] #: stamp
                  saved_stamp, saved_value = cache[path]
                  if stamp == saved_stamp
                    saved_value
                  else
                    current = [target, stat.size, Digest::SHA256.file(path).hexdigest] #: file_fingerprint
                    cache[path] = [stamp, current]
                    current
                  end
                end
        [path, value]
      rescue Errno::ENOENT, Errno::ENOTDIR, Errno::EACCES
        cache.delete(path)
        [path, nil]
      end
    end

    def watch(path, interval: 0.3, on_error: nil, format_error: Diagnostics.method(:format))
      inputs = [File.expand_path(path)]
      previous = nil #: fingerprints?
      cache = {} #: cache
      last_error = nil
      retry_at = nil #: Float?
      loop do
        before = fingerprint(inputs, cache:)
        if before != previous || (retry_at && Process.clock_gettime(Process::CLOCK_MONOTONIC) >= retry_at)
          begin
            # A filesystem timestamp can lag the process clock by a tick.
            started = Time.now - 0.01
            result = yield
            inputs = ([File.expand_path(path)] + Array(result.is_a?(Deck::Rendered) ? result.inputs : result)).uniq
            # Preserve the pre-build stamp so edits during compilation trigger another build.
            discovered = inputs - before.keys
            stamps = before.slice(*inputs).merge(fingerprint(discovered, cache:))
            previous = stamps
            cache.keep_if { |file, _| inputs.include?(file) }
            discovered.each do |file|
              # Recheck a newly discovered input if it changed while it was being read.
              stamps.delete(file) if File.exist?(file) && File.stat(file).ctime >= started
            rescue Errno::ENOENT, Errno::ENOTDIR
              stamps.delete(file)
            end
            last_error = nil
            retry_at = nil
          rescue BuildError => e
            message = format_error.call(e)
            if message != last_error
              on_error ? on_error.call(message) : warn(message)
            end
            inputs |= [File.dirname(File.expand_path(path)), e.file].compact
            previous = before.merge(fingerprint(inputs - before.keys, cache:))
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
