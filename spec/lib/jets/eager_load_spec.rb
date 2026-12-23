RSpec.describe Jets::Application::Bootstrap do
  initializer = described_class.initializers.find { |item| item.name == :set_eager_load }

  [[nil, nil, false], [nil, false, false], [nil, true, true],
    [false, true, false], [true, false, true]].each do |setting, cache, expected|
    it "sets eager_load to #{expected} for eager_load=#{setting.inspect} and cache_classes=#{cache.inspect} without warning" do
      config = ActiveSupport::OrderedOptions.new
      config.cache_classes = cache
      config.eager_load = setting
      app = Struct.new(:config).new(config)

      expect { initializer.bind(app).run }.not_to output.to_stderr
      expect(config.eager_load).to be(expected)
    end
  end
end
