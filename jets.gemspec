lib = File.expand_path("../lib", __FILE__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require "jets/version"
require "jets/rdoc"

Gem::Specification.new do |spec|
  spec.name = "jets"
  spec.version = Jets::VERSION
  spec.author = "Tung Nguyen"
  spec.email = "tongueroo@gmail.com"
  spec.summary = "Ruby Serverless Framework"
  spec.description = "Jets is a framework that allows you to create serverless applications with a beautiful language: Ruby. The separate Jets CLI deploys the application to AWS Lambda."
  spec.homepage = "https://rubyonjets.com"
  spec.license = "MIT"

  spec.required_ruby_version = [">= 2.7.0"]
  spec.rdoc_options += Jets::Rdoc.options

  # Only ship tracked framework code, templates, the license and the README.
  # Local vendor trees can contain complete bundles and private build inputs.
  paths = %w[lib engines/internal LICENSE.txt README.md]
  spec.files = IO.popen(["git", "-C", __dir__, "ls-files", "-z", "--", *paths], &:read).split("\0")
  unless $?.success? && %w[lib/jets.rb engines/internal/lib/internal/engine.rb LICENSE.txt README.md].all? { |file| spec.files.include?(file) }
    raise "Build the Jets gem from a complete Git checkout"
  end
  # A tracked file can still be a local build input or a retired deployer.
  # Fail the build itself, even when it runs outside script/check-package.
  retired = %r{\Alib/jets/(?:
    builders/|cfn/|stack/|authorizer/|commands/(?:build|delete|deploy|gems)/|
    (?:cli|commands|command/(?:api|aws)_helpers|aws_services/(?:s3_bucket|stack_status)|rule/dsl)\.rb\z
  )}x
  inputs = %r{(?:\A|/)(?:vendor|node_modules|\.bundle|\.git)/|\.(?:gem|zip|tgz|gz|pem|key|p12|so|o|go)\z}i
  spec.files.each do |file|
    env_file = File.basename(file).start_with?(".env") && file != "lib/jets/generators/overrides/app/templates/.env"
    if env_file || file.match?(retired) || file.match?(inputs) || File.symlink?(File.join(__dir__, file))
      raise "Unexpected Jets package input: #{file}"
    end
  end
  spec.require_paths = ["lib"]

  spec.add_dependency "actionmailer", "~> 7.0.8"
  spec.add_dependency "actionpack", "~> 7.0.8"
  spec.add_dependency "actionview", "~> 7.0.8"
  spec.add_dependency "activemodel", "~> 7.0.8"
  spec.add_dependency "activerecord", "~> 7.0.8"
  spec.add_dependency "activesupport", "~> 7.0.8"
  spec.add_dependency "railties", "~> 7.0.8" # for ActiveRecord database_tasks.rb

  spec.add_dependency "aws-mfa-secure", "~> 0.4.0"
  spec.add_dependency "aws-sdk-cloudformation"
  spec.add_dependency "aws-sdk-cloudwatchlogs"
  spec.add_dependency "aws-sdk-dynamodb"
  spec.add_dependency "aws-sdk-kinesis"
  spec.add_dependency "aws-sdk-lambda"
  spec.add_dependency "aws-sdk-s3"
  spec.add_dependency "aws-sdk-sns"
  spec.add_dependency "aws-sdk-sqs"
  spec.add_dependency "aws-sdk-ssm"
  spec.add_dependency "cfn_camelizer", ">= 0.4.9"
  spec.add_dependency "cli-format", ">= 0.4.0"
  spec.add_dependency "csv" # Ruby 3.4 and later load CSV from a separate gem.
  spec.add_dependency "dotenv", ">= 3.1"
  spec.add_dependency "dsl_evaluator", ">= 0.3.0" # for DslEvaluator.print_code
  spec.add_dependency "hashie"
  spec.add_dependency "logger"
  spec.add_dependency "jets-html-sanitizer"
  spec.add_dependency "kramdown"
  spec.add_dependency "memoist"
  spec.add_dependency "mini_mime"
  spec.add_dependency "mutex_m"
  spec.add_dependency "rack"
  spec.add_dependency "rainbow"
  spec.add_dependency "recursive-open-struct"
  spec.add_dependency "text-table"
  spec.add_dependency "thor"
  spec.add_dependency "zeitwerk", ">= 2.6.0"

  spec.add_development_dependency "bundler"
  spec.add_development_dependency "byebug"
  spec.add_development_dependency "rake"
  spec.add_development_dependency "rdoc"
  spec.add_development_dependency "render_me_pretty"
  spec.add_development_dependency "rspec"
end
