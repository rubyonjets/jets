require "tmpdir"

describe Jets::AppDefinition::SimpleFunction do
  it "distinguishes a shared role ARN from role names and existing ARNs" do
    [:Role, "role"].each do |key|
      settings = {key => Jets::Stack.get_att(:worker_role, :arn), :Timeout => 45}
      expect(described_class.extract_role!(settings, "Custom.notice")).to eq("WorkerRole")
      expect(settings).to eq({Timeout: 45})
    end
    arn = {Role: "arn:aws:iam::123456789012:role/Worker"}
    expect(described_class.extract_role!(arn, "Custom.notice")).to be_nil
    expect(arn).to have_key(:Role)
    [Jets::Stack.ref(:worker_role), Jets::Stack.get_att(:worker_role, :role_id),
      {"Fn::GetAtt" => ["Worker", "Arn"], "Ref" => "Other"}].each do |value|
      expect { described_class.extract_role!({Role: value}, "Custom.notice") }.to raise_error(Jets::Error, /get_att/)
    end
    expect {
      described_class.extract_role!(arn.merge(role: Jets::Stack.get_att(:worker, :arn)), "Custom.notice")
    }.to raise_error(Jets::Error, /Duplicate/)
  end

  it "accepts a single literal shared Lambda name without changing the handler" do
    name = "Orders-" + "x" * 57
    [:FunctionName, "function_name"].each do |key|
      settings = {key => name, :Handler => "alerts.notify"}
      expect(described_class.extract_name!(settings, "Custom.notice")).to eq(name)
      expect(settings).to eq({Handler: "alerts.notify"})
    end
    [nil, "", name + "x", "invalid:alias", "a/b", {Ref: "Other"}].each do |value|
      expect { described_class.extract_name!({FunctionName: value}, "Custom.notice") }.to raise_error(Jets::Error)
    end
    expect {
      described_class.extract_name!({function_name: "a", FunctionName: "b"}, "Custom.notice")
    }.to raise_error(Jets::Error, /Duplicate/)
  end

  it "selects a method in a Ruby file directly inside the shared functions directory" do
    properties = {Handler: "notices.deliver", Timeout: 45}
    expect(described_class.extract_handler!(properties, "notices")).to eq(%w[notices deliver])
    expect(properties).to eq({Timeout: 45})
    expect(described_class.extract_handler!({}, "notices")).to eq(%w[notices lambda_handler])
    expect(described_class.extract_handler!({handler: "mail_box.deliver"}, "notices")).to eq(%w[mail_box deliver])

    [nil, "sub/mail.deliver", "notices", "../notices.deliver", "notices.run.extra", "mail.rb.deliver", ".deliver"].each do |entry|
      expect { described_class.extract_handler!({handler: entry}, "notices") }.to raise_error(Jets::Error)
    end
    expect {
      described_class.extract_handler!({Handler: "notices.one", handler: "notices.two"}, "notices")
    }.to raise_error(Jets::Error, /Duplicate/)
  end

  it "checks the selected top-level method without running the script" do
    Dir.mktmpdir do |dir|
      root = Pathname.new(dir)
      allow(Jets).to receive(:root).and_return(root)
      file = "app/shared/functions/notices.rb"
      root.join(file).dirname.mkpath
      root.join(file).write(<<~RUBY)
        raise "must not run at build time"
        def deliver(context:, event:)
        end
        def wrong(event)
        end
        class Nested
          def hidden(event:, context:)
          end
        end
      RUBY

      expect(described_class.read(file, "deliver")).to eq("notices")
      %w[wrong hidden lambda_handler].each do |entry|
        expect { described_class.read(file, entry) }.to raise_error(Jets::Error, /Define def #{entry}/)
      end
    end
  end
end
