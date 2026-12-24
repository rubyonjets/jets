require "open3"

describe Jets::Names do
  it "exposes the app name and CloudFormation stack in Ruby" do
    expect(Jets.config.app.name).to eq("demo")
    expect(Jets.config.project_name).to eq("demo")
    expect(Jets.app).to eq("demo")
    expect(Jets).not_to respond_to(:project_name)
    expect(Jets.stack).to eq("demo-test")
    expect(described_class.parent_stack_name).to eq(Jets.stack)
  end

  it "keeps the previous config accessor and other app options" do
    config = Jets::Application::Configuration.new(Jets.root)
    config.app.domain = "example.test"
    config.project_name = "orders"
    expect(config.app.name).to eq("orders")
    config.app.name = "api"
    expect(config.project_name).to eq("api")
    expect(config.app.domain).to eq("example.test")
  end

  it "keeps the stack and table namespace when migrating a checkout with a different name" do
    Dir.mktmpdir do |dir|
      Dir.mkdir("#{dir}/config")
      env = {"JETS_ROOT" => dir, "JETS_PROJECT_NAME" => nil, "JETS_ENV" => "production", "JETS_PREVIEW" => "green"}
      %w[config.project_name config.app.name Jets.config.project_name].each do |setting|
        File.write("#{dir}/config/application.rb", <<~RUBY)
          # config.project_name = "ignored"
          config.app.domain = "example.test"
          #{setting} = 'order_api' # preserve this name
        RUBY
        out, err, status = Open3.capture3(env, RbConfig.ruby, "-I#{File.expand_path("lib")}", "-rjets",
          "-e", "puts Jets.app, Jets.stack, Jets.table_namespace", chdir: dir)
        expect(status).to be_success, err
        expect(out.lines.map(&:chomp)).to eq(%w[order_api order-api-production-green order_api-production])
      end
    end
  end

  it "rejects conflicting names instead of choosing a deployment target" do
    allow(File).to receive(:read).and_call_original
    allow(File).to receive(:read).with(Jets.root.join("config/application.rb")).and_return(<<~RUBY)
      config.project_name = "orders"
      config.app.name = "other"
    RUBY
    expect { Jets.parsed_project_name(true) }.to raise_error(ArgumentError, /Conflicting app names/)
  end

  it "warns once on stderr while keeping the legacy getter current" do
    env = {"JETS_PROJECT_NAME" => "orders", "JETS_ENV" => "dev", "JETS_PREVIEW" => "pr-42"}
    out, err, status = Open3.capture3(env, RbConfig.ruby, "-Ilib", "-rjets", "-e", <<~RUBY)
      puts Jets.project_namespace
      ENV.delete("JETS_PREVIEW")
      puts Jets.project_namespace
    RUBY
    expect(status).to be_success, err
    expect(out.lines.map(&:chomp)).to eq(%w[orders-dev-pr-42 orders-dev])
    expect(err.scan("Jets.project_namespace is deprecated. Use Jets.stack").size).to eq(1)
  end

  it "uses the deployment override and normalizes underscores only in the stack" do
    original = ENV.to_h
    ENV["JETS_PROJECT_NAME"] = "order_api"
    ENV["JETS_PREVIEW"] = "pr-42"
    expect(Jets.app).to eq("order_api")
    expect(Jets.stack).to eq("order-api-test-pr-42")
  ensure
    ENV.replace(original)
  end
end
