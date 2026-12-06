# frozen_string_literal: true

require "digest"
require "fileutils"
require "tmpdir"

module Suada
  module OutputLock
    def self.synchronize(directory)
      if Gem.win_platform?
        # Windows cannot flock a directory. Keep the lock out of the exported files.
        lock_dir = File.join(ENV.fetch("LOCALAPPDATA") { Dir.tmpdir }, "Suada", "locks")
        FileUtils.mkdir_p(lock_dir)
        identity = Digest::SHA256.hexdigest(File.realpath(directory).downcase)
        path = File.join(lock_dir, identity)
        mode = File::RDWR | File::CREAT
      else
        path = directory
        mode = File::RDONLY
      end
      File.open(path, mode, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      end
    end
  end
end
