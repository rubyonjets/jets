describe Jets::AwsInfo do
  it "reads only the current stack and caches a successful bucket lookup" do
    allow(Jets).to receive(:env).and_return("development".inquiry)
    allow(Jets).to receive(:stack).and_return("orders-dev-green")
    client = Aws::CloudFormation::Client.new(stub_responses: true)
    allow(subject).to receive(:cfn).and_return(client)
    stack = {stack_name: "orders-dev-green", creation_time: Time.now, stack_status: "CREATE_COMPLETE"}
    client.stub_responses(:describe_stacks,
      {stacks: [stack]},
      {stacks: [stack.merge(outputs: [{output_key: "ArtifactBucket", output_value: "private-artifacts"}])]})

    expect { subject.s3_bucket }.to raise_error(Jets::Error, /Missing ArtifactBucket/)
    2.times { expect(subject.s3_bucket).to eq "private-artifacts" }
    expect(client.api_requests.map { |request| request[:params] }).to eq([{stack_name: "orders-dev-green"}] * 2)
  end
end
