require "open3"

RSpec.describe "Jets deployment environments" do
  # Each process boots once. Do not reuse the suite's memoized test application.
  def context_for(target, rails: nil, rack: nil, preview: nil, files: [], dotenv: nil)
    Dir.mktmpdir do |dir|
      root = Pathname(dir)
      root.join(".env").write(dotenv) if dotenv
      root.join("config/environments").mkpath
      files.each { |name| root.join("config/environments/#{name}.rb").write("") }
      env = {
        "JETS_ENV" => target, "RAILS_ENV" => rails, "RACK_ENV" => rack,
        "ON_AWS" => nil, "_HANDLER" => nil, "JETS_ROOT" => dir, "JETS_PREVIEW" => preview, "JETS_PROJECT_NAME" => "orders"
      }
      out, err, status = Open3.capture3(env, RbConfig.ruby, "-Ilib", "-rjets", "-e", <<~CODE)
        Jets::Dotenv.load!
        config = Jets::Engine::Configuration.new(Jets.root)
        settings = config.paths["config/environments"].existent.first
        puts JSON.generate([
          Jets.stack, Jets.table_namespace, Jets.env, ENV["JETS_ENV"],
          ENV["RAILS_ENV"], ENV["RACK_ENV"], Jets::Bundle.bundler_groups.last,
          Jets.development_mode?, settings && File.basename(settings)
        ])
      CODE
      expect(status).to be_success, err
      JSON.parse(out)
    end
  end

  it "defaults to dev with conventional development settings" do
    expect(context_for(nil, files: %w[development])).to eq(
      %w[orders-dev orders-dev dev dev development development development] + [true, "development.rb"]
    )
  end

  it "uses production settings for prod and keeps the preview out of shared table names" do
    expect(context_for("prod", preview: "green", files: %w[production])).to eq(
      %w[orders-prod-green orders-prod prod prod production production production] + [false, "production.rb"]
    )
  end

  it "keeps QA isolated when running with production settings" do
    expect(context_for("qa", rails: "production", files: %w[qa production])).to eq(
      %w[orders-qa orders-qa qa qa production production production] + [false, "qa.rb"]
    )
  end

  it "preserves both overrides and prefers the exact deployment file" do
    expect(context_for("prod", rails: "development", rack: "production", files: %w[prod production])).to eq(
      %w[orders-prod orders-prod prod prod development production development] + [false, "prod.rb"]
    )
  end

  it "keeps process overrides and deployment selectors when loading local settings" do
    values = "JETS_ENV=prod\nRAILS_ENV=development\nRACK_ENV=production\n"
    expect(context_for("qa", rails: "production", dotenv: values)).to eq(
      %w[orders-qa orders-qa qa qa production production production] + [false, nil]
    )
  end

  it "keeps staging literal and never selects a deployment from Rack" do
    expect(context_for("staging", rack: "production", files: %w[production])).to eq(
      %w[orders-staging orders-staging staging staging production production production] + [false, nil]
    )
  end
end
