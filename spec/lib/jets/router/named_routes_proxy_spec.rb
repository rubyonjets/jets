describe Jets::Router::Helpers::NamedRoutes::Proxy do
  it "recognizes path helpers and their URL equivalents" do
    helpers = Module.new do
      def orders_path
        "/orders"
      end
    end
    proxy = described_class.new(Object.new, helpers)

    expect(proxy).to respond_to(:orders_path, :orders_url)
    expect(proxy.method(:orders_path).call).to eq("/orders")
    expect(proxy).not_to respond_to(:missing_url)
  end
end
