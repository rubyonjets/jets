require "tmpdir"

RSpec.describe Jets::Remote::Download do
  let(:client) { Aws::S3::Client.new(stub_responses: true, region: "us-west-2") }
  let(:download) { described_class.new("deploy") }
  let(:prefix) { "jets/sigs/test" }

  before do
    allow(download).to receive(:sig).and_return("test")
    allow(download).to receive(:s3_bucket).and_return("test-bucket")
    allow(download).to receive(:s3).and_return(client)
    allow(download).to receive(:s3_resource).and_return(Aws::S3::Resource.new(client: client))
    allow(download).to receive(:log).and_return(double(debug: nil))
    client.stub_responses(:list_objects, contents: [{key: "#{prefix}/templates/nested/app.yml"}])
    client.stub_responses(:head_object, content_length: 4)
    client.stub_responses(:get_object, lambda { |ctx| {body: ctx.params[:key].end_with?("Dockerfile") ? "FROM" : "yaml"} })
  end

  it "downloads nested templates and the Dockerfile without SDK deprecation warnings" do
    Dir.mktmpdir do |root|
      allow(Jets).to receive(:build_root).and_return(root)
      expect { download.download_built }.not_to output(/DEPRECATION WARNING|deprecated method/i).to_stderr
      expect(File.read("#{root}/templates/nested/app.yml")).to eq("yaml")
      expect(File.read("#{root}/docker/Dockerfile")).to eq("FROM")
    end
  end

  it "propagates S3 download failures" do
    Dir.mktmpdir do |root|
      allow(Jets).to receive(:build_root).and_return(root)
      client.stub_responses(:get_object, "AccessDenied")
      expect { download.download_templates }.to raise_error(Aws::S3::Errors::AccessDenied)
    end
  end
end
