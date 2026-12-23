describe Jets::AwsServices::GlobalMemoist do
  it "reuses a client across instances until a caller requests a refresh" do
    service = Class.new do
      include Jets::AwsServices::GlobalMemoist

      def example_client
        Object.new
      end
      global_memoize :example_client
    end

    first = service.new.example_client
    expect(service.new.example_client).to equal(first)
    refreshed = service.new.example_client(true)
    expect(refreshed).not_to equal(first)
    expect(service.new.example_client).to equal(refreshed)
  end
end
