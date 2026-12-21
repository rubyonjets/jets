describe Jets::Shim::Config do
  describe "#framework" do
    around do |example|
      Jets::Framework.flush_cache
      example.run
    ensure
      Jets::Framework.flush_cache
    end

    it "detects Rails from the application's Gemfile" do
      Dir.chdir("spec/fixtures/shim/frameworks/rails") do
        expect(described_class.instance.framework).to eq("rails")
      end
    end
  end
end
