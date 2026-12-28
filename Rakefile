# frozen_string_literal: true

require "bundler/gem_tasks"
require "open3"
require "rspec/core/rake_task"
require "rubocop/rake_task"

RSpec::Core::RakeTask.new(:spec)
RuboCop::RakeTask.new

desc "Run each spec file in its own process, four at a time"
task :parallel_spec do
  files = Queue.new(FileList["spec/**/*_spec.rb"].sort_by { |file| -File.size(file) }).close
  failed = Array.new(4) do
    Thread.new do
      failures = []
      while (file = files.pop)
        output, status = Open3.capture2e("bundle", "exec", "rspec", file)
        puts output
        failures << file unless status.success?
      end
      failures
    end
  end.flat_map(&:value)
  abort "Failed spec files: #{failed.join(" ")}" if failed.any?
end

desc "Check the Ruby API and compiler phase transitions"
task :steep do
  sh "bundle exec steep check -j 2"
end

task default: %i[spec rubocop steep]
