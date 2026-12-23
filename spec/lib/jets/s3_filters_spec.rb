describe Jets::S3Filters do
  let(:topic) do
    {events: ["s3:ObjectCreated:Post"], topic_arn: "!Ref SnsTopic",
     filter: {key: {filter_rules: [{name: "prefix", value: "my+files%2F"}, {name: "suffix", value: "%2B.jpg"}]}}}
  end
  let(:options) { {notification_configuration: {topic_configurations: [topic]}} }

  def filters(current, legacy = {})
    config = double(events: double(s3: current), s3_event: legacy)
    described_class.for_app(config)
  end

  it "translates either configuration key and preserves separate event and path pairs" do
    second = {Events: ["s3:ObjectCreated:Copy"], TopicArn: "!Ref SnsTopic",
              Filter: {Key: {FilterRules: [{Name: "prefix", Value: "backup/"}]}}}
    options[:notification_configuration][:topic_configurations] << second
    expected = [{prefix: "my files/", suffix: "+.jpg", reasons: ["POST Object"]},
      {prefix: "backup/", reasons: ["CopyObject"]}]
    expect(filters(options)).to eq(expected)
    expect(filters({}, options)).to eq(expected)
  end

  it "keeps creation and deletion filters separate for the same key" do
    topic[:events] = %w[s3:ObjectCreated:Put s3:ObjectRemoved:DeleteMarkerCreated]
    path = {prefix: "my files/", suffix: "+.jpg"}
    expect(filters(options)).to eq([path.merge(reasons: ["PutObject"]), path.merge(deletion_types: ["Delete Marker Created"])])
    topic[:events] = %w[s3:ObjectCreated:* s3:ObjectRemoved:*]
    topic.delete(:filter)
    expect(filters(options)).to eq([{}, {deletion_types: ["Permanently Deleted", "Delete Marker Created"]}])
  end

  it "rejects conflicting settings, unsupported destinations and invalid filters" do
    expect(filters(configure_bucket: false)).to be_nil
    expect { filters(configure_bucket: true) }.to raise_error(Jets::Error, /configure_bucket/)
    expect { filters(options.merge(configure_bucket: false)) }.to raise_error(Jets::Error, /inactive/)
    expect { filters(options, options) }.to raise_error(Jets::Error, /Choose one/)
    expect { filters(notification_configuration: {queue_configurations: []}) }.to raise_error(Jets::Error, /queue_configurations/)
    expect { filters(notification_configuration: {topic_configurations: []}) }.to raise_error(Jets::Error, /topic_configurations/)
    config = ->(entry) { filters(notification_configuration: {topic_configurations: [entry]}) }
    expect { config.call(topic.merge(topic_arn: "other")) }.to raise_error(Jets::Error, /SnsTopic/)
    expect { config.call(topic.merge(filter: {})) }.to raise_error(Jets::Error)
    rules = topic.dig(:filter, :key, :filter_rules)
    rules << rules.first
    expect { filters(options) }.to raise_error(Jets::Error, /prefix/)
    rules.pop
    %w[%XX %FF %2A %00].each do |bad|
      rules.first[:value] = bad
      expect { filters(options) }.to raise_error(Jets::Error)
    end
  end

  it "allows the default notification alone and rejects it alongside a filter" do
    topics = options[:notification_configuration][:topic_configurations]
    topics.replace([{events: ["s3:ObjectCreated:*"], topic_arn: "!Ref SnsTopic"}])
    expect(filters(options)).to eq([{}])
    topics << topic
    expect { filters(options) }.to raise_error(Jets::Error, /every upload/)
  end
end
