describe Jets::Lambda::Definition do
  it "matches the CLI job names regardless of application inflections" do
    definition = described_class.new("Billing::HTTPJob", :send_api_report)
    allow(ActiveSupport::Inflector).to receive(:camelize).and_raise("Unexpected inflection")
    allow(ActiveSupport::Inflector).to receive(:underscore).and_raise("Unexpected inflection")
    expect(definition.namespace).to eq("BillingHTTPJobSendApiReport")
    expect(Jets::Names.function_suffix(definition.class_name, definition.meth)).to eq("billing-http_job-send_api_report")
  end

  context "PostsController" do
    let(:definition) do
      Jets::Lambda::Definition.new("PostsController", :index)
    end

    it "type" do
      expect(definition.type).to eq "controller"
    end
  end

  context "HardJob" do
    let(:definition) do
      Jets::Lambda::Definition.new("HardJob", :dig)
    end

    it "type" do
      expect(definition.type).to eq "job"
    end
  end

  context "HelloWorld which is anonyomous class" do
    let(:definition) do
      # functions are anonymoust classes which have a class_name of "".
      # We will fix the class name later when in FunctionConstructor.
      # This is tested in function_constructor_spec.rb.
      Jets::Lambda::Definition.new("", :world)
    end

    it "type" do
      expect(definition.type).to be nil
    end
  end
end
