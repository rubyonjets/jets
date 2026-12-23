describe Jets::Dotenv do
  # Boot caches the fixture environment. Each example tests an independent
  # application process with different file selection or SSM responses.
  around do |example|
    cached = described_class.class_variable_get(:@@vars)
    original = ENV.to_h
    described_class.class_variable_set(:@@vars, nil)
    example.run
  ensure
    described_class.class_variable_set(:@@vars, cached)
    ENV.replace(original)
  end

  it "uses the preview suffix for the stack and dotenv, keeping base table names" do
    ENV["JETS_PREVIEW"] = "pr-42"
    expect(Jets.stack).to eq("demo-test-pr-42")
    expect(Jets.table_namespace).to eq("demo-test")
    expect(described_class.new.dotenv_files.first).to end_with(".env.test.pr-42")
  end

  it "rejects legacy and invalid selectors before loading files" do
    ENV["JETS_EXTRA"] = "green"
    expect { Jets.stack }.to raise_error(ArgumentError, /JETS_PREVIEW/)
    ENV.delete("JETS_EXTRA")
    ENV["JETS_PREVIEW"] = "../invalid"
    expect { described_class.new.dotenv_files }.to raise_error(ArgumentError, /JETS_PREVIEW/)
  end

  describe "#load!" do
    it "ignores *.remote files unless JETS_ENV_REMOTE=1" do
      env = Jets::Dotenv.new(false).load!
      expect(env["ONLY_REMOTE"]).to eq nil
      expect(env["ONLY_LOCAL"]).to eq "1"
    end
    it "ignores *.local files when JETS_ENV_REMOTE=1" do
      env = Jets::Dotenv.new(true).load!
      expect(env["ONLY_REMOTE"]).to eq "1"
      expect(env["ONLY_LOCAL"]).to eq nil
    end
    it "preserves references without accessing Parameter Store during export" do
      allow(Jets::AppDefinition).to receive(:exporting?).and_return(true)
      expect(::Dotenv).to receive(:parse).and_return("EXAMPLE_PATH" => "ssm:relative", "EXAMPLE_NAME" => "SSM")
      expect(Aws::SSM::Client).not_to receive(:new)

      expect(Jets::Dotenv.new.load!).to eq("EXAMPLE_PATH" => "ssm:relative", "EXAMPLE_NAME" => "SSM")
    end

    it "replaces ssm:<relative-path> with SSM parameters prefixed with /<app-name>/<jets-env>/" do
      relative_path = "authenticated-url"
      value = "https://foo:bar@example.com"

      expect(::Dotenv).to receive(:parse).and_return(
        "AUTENTICATED_URL" => "ssm:#{relative_path}"
      )

      username_response_double = double(
        Aws::SSM::Types::GetParameterResult,
        parameter: Aws::SSM::Types::Parameter.new(value: value)
      )
      expect_any_instance_of(Aws::SSM::Client).to receive(:get_parameter)
        .with(name: "/demo/test/#{relative_path}", with_decryption: true)
        .and_return(username_response_double)

      env = Jets::Dotenv.new.load!

      expect(env.fetch("AUTENTICATED_URL")).to eq value
      expect(ENV.fetch("AUTENTICATED_URL")).to eq value
    end

    it "replaces ssm:/<absolute-path> with SSM parameters from the provided path" do
      absolute_path = "/absolute/path"
      value = "foo-bar"

      expect(::Dotenv).to receive(:parse).and_return(
        "ABSOLUTE_VARIABLE" => "ssm:#{absolute_path}"
      )

      absolute_response_double = double(
        Aws::SSM::Types::GetParameterResult,
        parameter: Aws::SSM::Types::Parameter.new(value: value)
      )
      expect_any_instance_of(Aws::SSM::Client).to receive(:get_parameter)
        .with(name: absolute_path, with_decryption: true)
        .and_return(absolute_response_double)

      env = Jets::Dotenv.new.load!

      expect(env.fetch("ABSOLUTE_VARIABLE")).to eq value
      expect(ENV.fetch("ABSOLUTE_VARIABLE")).to eq value
    end

    it "aborts the process with a helpful error if an SSM parameter is not found at AWS" do
      expect(::Dotenv).to receive(:parse).and_return(
        "ABSOLUTE_VARIABLE" => "ssm:/absolute/path"
      )

      expect_any_instance_of(Aws::SSM::Client).to receive(:get_parameter)
        .and_raise(Aws::SSM::Errors::ParameterNotFound.new(Seahorse::Client::RequestContext.new, ""))

      expect { Jets::Dotenv.new.load! }
        .to raise_error(SystemExit)
        .and output(/Error loading/).to_stderr
    end
  end
end
