require "open3"

describe Jets::Names do
  it "exposes the app name and CloudFormation stack in Ruby" do
    expect(Jets.app).to eq("demo")
    expect(Jets).not_to respond_to(:project_name)
    expect(Jets.stack).to eq("demo-test")
    expect(described_class.parent_stack_name).to eq(Jets.stack)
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
