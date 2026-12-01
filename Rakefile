# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"
require "rubocop/rake_task"

RSpec::Core::RakeTask.new(:spec)
RuboCop::RakeTask.new

desc "Check the Ruby API and compiler phase transitions"
task :steep do
  sh "bundle exec steep check -j 2"
end

task default: %i[spec rubocop steep]
