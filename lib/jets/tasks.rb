# frozen_string_literal: true

require "rake"

# Load Jets Rakefile extensions
%w[
  framework
  log
  middleware
  misc
  tmp
  zeitwerk
].tap { |arr|
  arr << "statistics" if Rake.application.current_scope.empty?
  arr << "dynamodb" if defined?(Dynomite::Engine)
}.each do |task|
  load "jets/tasks/#{task}.rake"
end
