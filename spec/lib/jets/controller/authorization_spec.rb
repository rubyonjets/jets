describe Jets::Controller::Base do
  it "rejects every controller-level API Gateway access control" do
    {
      authorizer: ["main#protect", {only: [:show]}],
      authorization_type: ["AWS_IAM"],
      authorization_scopes: [%w[read]],
      api_key_required: [true]
    }.each do |option, arguments|
      expect { Class.new(described_class).public_send(option, *arguments) }
        .to raise_error(Jets::Error, /API Gateway #{option}/)
    end
  end
end
