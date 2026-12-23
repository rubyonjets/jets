require "dotenv"

class Jets::Dotenv
  def self.load!(remote = false)
    new(remote).load!
  end

  def initialize(remote = false)
    @remote = ENV["JETS_ENV_REMOTE"] || remote
  end

  # @@vars cache to prevent multiple calls to Ssm
  # Tricky note: The cache also prevents the second call to Dotenv.load from
  # returning {} vars. Dotenv 3.0 will not return the vars if it has already been loaded
  # in the ENV. We want this side-effect due to the new way Dotenv 3.0 works.
  @@vars = nil
  def load!
    return @@vars if @@vars
    return if on_aws? # this prevents ssm calls if used in dotenv files
    vars = ::Dotenv.parse(*dotenv_files)
    vars.except!("JETS_ENV", "JETS_PREVIEW", "JETS_PREVIEW_LIMIT")
    values = Ssm.new(vars).interpolate!
    Jets.apply_runtime_settings(values) if values.key?("RAILS_ENV") || values.key?("RACK_ENV")
    @@vars = values
  end

  def on_aws?
    return true if ENV["ON_AWS"]
    !!ENV["_HANDLER"] # https://docs.aws.amazon.com/lambda/latest/dg/lambda-environment-variables.html
  end

  # dotenv files with the following precedence:
  #
  # - .env.dev.pr-42 (highest when JETS_PREVIEW=pr-42)
  # - .env.dev.remote (2nd highest, only if JETS_ENV_REMOTE=1)
  # - .env.dev.local (unless JETS_ENV_REMOTE=1)
  # - .env.dev
  # - .env.local - This file is loaded for all environments _except_ `test` or unless JETS_ENV_REMOTE=1
  # - .env - The original (lowest)
  #
  def dotenv_files
    files = []

    files << root.join(".env.#{Jets.env}.#{Jets.preview}") if Jets.preview
    files << root.join(".env.#{Jets.env}.remote") if @remote
    files << root.join(".env.#{Jets.env}.local") unless @remote
    files << root.join(".env.#{Jets.env}")
    files << root.join(".env.local") unless Jets.env.test? || @remote
    files << root.join(".env")

    files.compact.map(&:to_s)
  end

  def root
    Jets.root || Pathname.new(ENV["JETS_ROOT"] || Dir.pwd)
  end
end
