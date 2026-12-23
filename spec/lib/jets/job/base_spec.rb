describe Jets::Job::Base do
  let(:null) { double(:null).as_null_object }

  # by the time the class is finished loading into memory the rate and
  # cron configs will have been loaded so we can use them later to configure
  # the lambda functions
  context HardJob do
    it "definitions" do
      definitions = HardJob.all_public_definitions.keys
      expect(definitions).to eq [:dig, :drive, :lift]

      dig_definition = HardJob.all_public_definitions[:dig]
      expect(dig_definition).to be_a(Jets::Lambda::Definition)

      drive_definition = HardJob.all_public_definitions[:lift]
      expect(drive_definition).to be_a(Jets::Lambda::Definition)
    end

    it "definitions contains flatten Array structure" do
      definitions = HardJob.definitions
      expect(definitions.first).to be_a(Jets::Lambda::Definition)

      definition_names = definitions.map(&:name)
      expect(definition_names).to eq(HardJob.all_public_definitions.keys)
    end

    it "perform_now" do
      resp = HardJob.perform_now(:dig, {})
      expect(resp).to eq(done: "digging")
    end

    it "perform_later" do
      allow(HardJob).to receive(:aws_lambda).and_return(null)
      allow(HardJob).to receive(:on_lambda?).and_return(true)
      HardJob.perform_later(:dig, {})
      expect(null).to have_received(:invoke).with(function_name: "#{Jets.stack}-hard_job-dig", payload: "{}", invocation_type: "Event")
    end

    it "rejects an unknown target before making an AWS call" do
      allow(HardJob).to receive(:on_lambda?).and_return(true)
      expect(HardJob).not_to receive(:aws_lambda)
      expect(HardJob).not_to receive(:cfn)
      expect { HardJob.perform_later(:unknown) }.to raise_error(Jets::Error, /HardJob#unknown/)
    end

    it "resolves a generated physical name for a long job" do
      stack = "orders-" + "x" * 50
      allow(Jets).to receive(:stack).and_return(stack)
      allow(HardJob).to receive(:on_lambda?).and_return(true)
      allow(HardJob).to receive(:aws_lambda).and_return(null)
      client = Aws::CloudFormation::Client.new(stub_responses: true)
      allow(HardJob).to receive(:cfn).and_return(client)
      client.stub_responses(:describe_stack_resource, stack_resource_detail: {
        physical_resource_id: "generated-name", logical_resource_id: "HardJobDigFunction",
        resource_type: "AWS::Lambda::Function", last_updated_timestamp: Time.now,
        resource_status: "CREATE_COMPLETE"
      })

      HardJob.perform_later(:dig)
      expect(client.api_requests.last[:params]).to eq(stack_name: stack, logical_resource_id: "HardJobDigFunction")
      expect(null).to have_received(:invoke).with(function_name: "generated-name", payload: "{}", invocation_type: "Event")
    end
  end

  context EasyJob do
    it "definitions" do
      definitions = EasyJob.all_public_definitions.keys
      expect(definitions).to eq [:sleep]
    end
  end

  describe "scheduled event definitions" do
    it "keeps local schedules as declarations without building AWS resources" do
      definitions = HardJob.all_public_definitions
      expect(definitions.fetch(:dig).events).to eq([{type: "rate", every: "10 hours"}])
      expect(definitions.fetch(:lift).events).to eq([{type: "cron", expression: "0 */12 * * ? *"}])
    end

    it "keeps paused schedules on their own method" do
      stub_const("PausedJob", Class.new(Jets::Job::Base))
      PausedJob.class_eval do
        rate "1 hour", enabled: false
        cron "0 9 * * ? *", enabled: false
        def paused
        end

        rate "1 day", enabled: true
        def daily
        end
      end
      definitions = PausedJob.all_public_definitions
      expect(definitions.fetch(:paused).events).to eq([
        {type: "rate", every: "1 hour", enabled: false},
        {type: "cron", expression: "0 9 * * ? *", enabled: false}
      ])
      expect(definitions.fetch(:daily).events).to eq([{type: "rate", every: "1 day"}])
    end

    it "reports unsupported options while loading the job" do
      expect { HardJob.rate("1 hour", enabled: "false") }.to raise_error(Jets::Error, /true or false/)
      expect { HardJob.cron("") }.to raise_error(Jets::Error, /schedule string/)
      expect { HardJob.rate("1 hour", target: "test") }.to raise_error(Jets::Error, /Unsupported or duplicate/)
      expect { HardJob.cron("0 9 * * ? *", description: "x" * 513) }.to raise_error(Jets::Error, /description/)
      expect { HardJob.schedule_job("every hour") }.to raise_error(Jets::Error, /schedule_job/)
    end
  end

  it "preserves wrapped schedules and descriptions per method" do
    stub_const("ReportJob", Class.new(Jets::Job::Base))
    ReportJob.class_eval do
      schedule_job "rate(10 minutes)", Description: "Frequent"
      def frequent
      end

      schedule_job "cron(0 9 * * ? *)", description: "Morning", enabled: false
      def morning
      end
    end
    jobs = ReportJob.all_public_definitions
    expect(jobs.fetch(:frequent).events).to eq([{type: "rate", every: "10 minutes", description: "Frequent"}])
    expect(jobs.fetch(:morning).events).to eq([{type: "cron", expression: "0 9 * * ? *", description: "Morning", enabled: false}])
  end

  it "keeps each Jets 5 schedule, rule state and pattern on the intended method" do
    stub_const("DigestJob", Class.new(Jets::Job::Base))
    DigestJob.class_eval do
      rate "1 hour"
      cron "0 9 ? * MON-FRI *", State: "DISABLED", Description: "Weekday"
      rule_event ScheduleExpression: "cron(0 11 ? * SAT,SUN *)", State: "ENABLED"
      rule_event event_pattern: {detail_type: ["Change"]}, schedule_expression: "rate(1 day)", state: "DISABLED"
      def perform
      end

      def audit
      end
    end
    jobs = DigestJob.all_public_definitions
    expect(jobs.fetch(:perform).events).to eq([
      {type: "rate", every: "1 hour"},
      {type: "cron", expression: "0 9 ? * MON-FRI *", enabled: false, description: "Weekday"},
      {type: "cron", expression: "0 11 ? * SAT,SUN *"},
      {type: "rule", every: "1 day", enabled: false, pattern: {"detail-type" => ["Change"]}}
    ])
    expect(jobs.fetch(:audit).events).to be_empty
  end

  it "rejects ambiguous or invalid rule properties before export" do
    expect { HardJob.rate("1 day", state: false) }.to raise_error(Jets::Error, /State/)
    expect { HardJob.cron("0 9 * * ? *", State: "ENABLED", enabled: false) }.to raise_error(Jets::Error, /State/)
    expect { HardJob.rule_event(ScheduleExpression: "hourly") }.to raise_error(Jets::Error, /schedule_job/)
    expect { HardJob.rule_event(ScheduleExpression: "rate(1 day)", event_pattern: {}) }.to raise_error(Jets::Error, /detail_type/)
    expect { HardJob.rule_event(event_pattern: {detail_type: ["A"]}, source: ["B"]) }.to raise_error(Jets::Error, /pattern fields/)
    expect { HardJob.rule_event(schedule_expression: "rate(1 day)", ScheduleExpression: "rate(2 days)") }.to raise_error(Jets::Error, /duplicate/)
  end

  it "keeps queue properties separate from consumer batching" do
    stub_const("OrderJob", Class.new(Jets::Job::Base))
    OrderJob.class_eval do
      sqs_event :generate_queue, batch_size: 10, queue_properties: {message_retention_period: 345600, DelaySeconds: 0}
      def handle
      end

      sqs_event "existing", BatchSize: 50, MaximumBatchingWindowInSeconds: 1, enabled: false
      def batch
      end
    end
    jobs = OrderJob.all_public_definitions
    props = {message_retention_period: 345600, delay_seconds: 0}
    created = {mode: "create", batch_size: 10, queue_properties: props}
    existing = {mode: "existing", name: "existing", batch_size: 50, maximum_batching_window_in_seconds: 1}
    expect(jobs.fetch(:handle).events).to eq([{type: "sqs", queue: created}])
    expect(jobs.fetch(:batch).events).to eq([{type: "sqs", enabled: false, queue: existing}])
  end

  it "keeps KMS settings on the selected queue and accepts both Jets 5 key styles" do
    stub_const("EncryptedJob", Class.new(Jets::Job::Base))
    EncryptedJob.class_eval do
      sqs_event :generate_queue, queue_properties: {KmsDataKeyReusePeriodSeconds: 60, kms_master_key_id: "alias/orders"}
      def process
      end

      sqs_event :generate_queue
      def other
      end
    end
    jobs = EncryptedJob.all_public_definitions
    expect(jobs.fetch(:process).events.first.dig(:queue, :queue_properties)).to eq(
      kms_master_key_id: "alias/orders", kms_data_key_reuse_period_seconds: 60
    )
    expect(jobs.fetch(:other).events.first.fetch(:queue)).not_to have_key(:queue_properties)
    expect(Jets::QueueProperties.parse({KmsMasterKeyId: "alias/orders", kms_data_key_reuse_period_seconds: 86_400}, "List"))
      .to eq(kms_master_key_id: "alias/orders", kms_data_key_reuse_period_seconds: 86_400)
  end

  it "rejects ambiguous key settings on generated and shared queues" do
    [{kms_master_key_id: " "}, {KmsMasterKeyId: "{{resolve:ssm:key}}"}, {kms_master_key_id: 3},
      {KmsMasterKeyId: "alias/orders", kms_master_key_id: "alias/other"}, {kms_data_key_reuse_period_seconds: 60},
      {KmsMasterKeyId: "alias/orders", KmsDataKeyReusePeriodSeconds: 59},
      {kms_master_key_id: "alias/orders", kms_data_key_reuse_period_seconds: 86_401}].each do |props|
      expect { HardJob.sqs_event(:generate_queue, queue_properties: props) }.to raise_error(Jets::Error, /queue_properties/)
    end
  end

  it "rejects unsafe queue overrides before touching a queue" do
    expect { HardJob.sqs_event("orders", queue_properties: {}) }.to raise_error(Jets::Error, /generate_queue/)
    expect { HardJob.sqs_event("orders.fifo", batch_size: 11) }.to raise_error(Jets::Error, /FIFO/)
    expect { HardJob.sqs_event("orders", batch_size: 11) }.to raise_error(Jets::Error, /maximum_batching/)
    expect { HardJob.sqs_event("orders", batch_size: 0) }.to raise_error(Jets::Error, /batch_size/)
    [{delay_seconds: -1}, {VisibilityTimeout: 43_201}, {tags: []}, {message_retention_period: 59}].each do |props|
      expect { HardJob.sqs_event(:generate_queue, queue_properties: props) }.to raise_error(Jets::Error, /queue_properties/)
    end
  end

  it "requires a literal source ARN, a stream position and the job's own target for raw mappings" do
    queue = "arn:aws:sqs:us-west-2:123456789012:orders"
    stream = "arn:aws:kinesis:us-west-2:123456789012:stream/orders"
    [{}, {event_source_arn: "orders"}, {EventSourceArn: stream}, {EventSourceArn: queue, event_source_arn: queue},
      {EventSourceArn: queue, FunctionName: "another"}, {EventSourceArn: queue, queue_properties: {}}].each do |props|
      expect { HardJob.event_source_mapping(props) }.to raise_error(Jets::Error, /event_source_mapping/)
    end
    expect { HardJob.event_source_mapping(EventSourceArn: stream, StartingPosition: "ANY") }.to raise_error(Jets::Error, /position/)
    expect { HardJob.event_source_mapping(EventSourceArn: queue, BatchSize: 0) }.to raise_error(Jets::Error, /batch_size/)
  end

  it "names unsupported triggers immediately without resolving AWS resources" do
    %i[event_pattern events_rule].each do |trigger|
      expect { HardJob.public_send(trigger, "legacy") }.to raise_error(Jets::Error, /#{trigger} on HardJob/)
    end
  end

  it "keeps log filters and IoT payloads on their declared methods" do
    stub_const("SensorsJob", Class.new(Jets::Job::Base))
    SensorsJob.class_eval do
      log_event "/orders/api", FilterPattern: "ERROR"
      def errors
      end

      log_event "/other"
      def all_logs
      end

      iot_event "SELECT device FROM 'sensors/+'"
      def readings
      end

      iot_event TopicRulePayload: {Sql: "SELECT * FROM 'lab'", RuleDisabled: true,
                                   AwsIotSqlVersion: "2016-03-23", Description: "Lab"}
      def lab
      end

      iot_event sql: "SELECT * FROM 'test'", rule_disabled: false
      def other
      end
    end
    jobs = SensorsJob.all_public_definitions
    expect(jobs.fetch(:errors).events).to eq([{type: "log", log: {group: "/orders/api", filter_pattern: "ERROR"}}])
    expect(jobs.fetch(:all_logs).events).to eq([{type: "log", log: {group: "/other", filter_pattern: ""}}])
    expect(jobs.fetch(:readings).events).to eq([{type: "iot", iot: {sql: "SELECT device FROM 'sensors/+'"}}])
    expect(jobs.fetch(:lab).events).to eq([{type: "iot", enabled: false,
                                            iot: {sql: "SELECT * FROM 'lab'", aws_iot_sql_version: "2016-03-23", description: "Lab"}}])
    expect(jobs.fetch(:other).events).to eq([{type: "iot", iot: {sql: "SELECT * FROM 'test'"}}])
  end

  it "rejects invalid log filters and ambiguous topic rules" do
    expect { HardJob.log_event("bad:*") }.to raise_error(Jets::Error, /log group/)
    expect { HardJob.log_event("logs", FilterPattern: "ERROR", filter_pattern: "") }.to raise_error(Jets::Error, /duplicate/)
    expect { HardJob.log_event("logs", enabled: false) }.to raise_error(Jets::Error, /Unsupported/)
    expect { HardJob.log_event("logs", filter_pattern: nil) }.to raise_error(Jets::Error, /filter_pattern/)
    expect { HardJob.iot_event(" ") }.to raise_error(Jets::Error, /SQL/)
    expect { HardJob.iot_event(Sql: "SELECT 1", Actions: []) }.to raise_error(Jets::Error, /Unsupported/)
    expect { HardJob.iot_event("SELECT 1", rule_disabled: false, enabled: false) }.to raise_error(Jets::Error, /boolean/)
    expect { HardJob.iot_event("SELECT 1", enabled: nil) }.to raise_error(Jets::Error, /true or false/)
    expect { HardJob.iot_event("SELECT 1", aws_iot_sql_version: "typo") }.to raise_error(Jets::Error, /sql_version/)
  end

  it "exports stream settings offline and leaves full stream ARNs unchanged" do
    stub_const("OrdersStreamJob", Class.new(Jets::Job::Base))
    stream = "arn:aws:dynamodb:us-east-1:123456789012:table/orders/stream/2026-12-01T00:00:00.000"
    OrdersStreamJob.class_eval do
      dynamodb_event "orders", BatchSize: 25, enabled: false
      def changes
      end

      dynamodb_event stream, StartingPosition: "LATEST"
      def fresh
      end

      kinesis_event "events"
      def ingest
      end

      kinesis_event "events", starting_position: "AT_TIMESTAMP", starting_position_timestamp: 123.5,
        maximum_batching_window_in_seconds: 10
      def replay
      end
    end
    jobs = OrdersStreamJob.all_public_definitions
    expect(jobs.fetch(:changes).events).to eq([{type: "dynamodb", enabled: false,
                                                stream: {name: "#{Jets.table_namespace}_orders", starting_position: "TRIM_HORIZON", batch_size: 25}}])
    expect(jobs.fetch(:fresh).events).to eq([{type: "dynamodb", stream: {arn: stream, starting_position: "LATEST"}}])
    expect(jobs.fetch(:ingest).events).to eq([{type: "kinesis", stream: {name: "events", starting_position: "LATEST"}}])
    expect(jobs.fetch(:replay).events).to eq([{type: "kinesis", stream: {name: "events", starting_position: "AT_TIMESTAMP",
                                                                         starting_position_timestamp: 123.5, maximum_batching_window_in_seconds: 10}}])
  end

  it "honors custom and disabled DynamoDB namespaces" do
    stub_const("ExternalTablesJob", Class.new(Jets::Job::Base))
    config = Jets.config.events.dynamodb
    allow(config).to receive(:table_namespace).and_return("external", false)
    allow(config).to receive(:table_namespace_separator).and_return("-")
    ExternalTablesJob.class_eval do
      dynamodb_event "orders"
      def namespaced
      end
      dynamodb_event "orders"
      def plain
      end
    end
    jobs = ExternalTablesJob.all_public_definitions
    expect(jobs.fetch(:namespaced).events.first.dig(:stream, :name)).to eq("external-orders")
    expect(jobs.fetch(:plain).events.first.dig(:stream, :name)).to eq("orders")
  end

  it "rejects ignored stream settings and invalid replay requests" do
    expect { HardJob.dynamodb_event("orders", batch_size: 0) }.to raise_error(Jets::Error, /batch_size/)
    expect { HardJob.kinesis_event("orders", enabled: nil) }.to raise_error(Jets::Error, /true or false/)
    expect { HardJob.dynamodb_event("orders", StartingPosition: "AT_TIMESTAMP", StartingPositionTimestamp: 0) }.to raise_error(Jets::Error, /timestamp/)
    expect { HardJob.kinesis_event("orders", StartingPosition: "AT_TIMESTAMP") }.to raise_error(Jets::Error, /timestamp/)
    expect { HardJob.kinesis_event("orders", StartingPositionTimestamp: 10) }.to raise_error(Jets::Error, /timestamp/)
    expect { HardJob.dynamodb_event("orders", BatchSize: 1, batch_size: 2) }.to raise_error(Jets::Error, /duplicate/)
    expect { HardJob.kinesis_event("orders", iam_policy: {}) }.to raise_error(Jets::Error, /Unsupported/)
  end

  it "rejects invalid partial batch responses and scaling, including duplicate spellings" do
    [nil, "ReportBatchItemFailures", ["unknown"], ["ReportBatchItemFailures"] * 2].each do |types|
      expect { HardJob.sqs_event("orders", FunctionResponseTypes: types) }.to raise_error(Jets::Error, /function_response_types/)
      expect { HardJob.kinesis_event("orders", function_response_types: types) }.to raise_error(Jets::Error, /function_response_types/)
    end
    [{}, nil, {maximum_concurrency: 1}, {maximum_concurrency: 1001}, {maximum_concurrency: "2"},
      {maximum_concurrency: 2, MaximumConcurrency: 3}].each do |options|
      expect { HardJob.sqs_event("orders", scaling_config: options) }.to raise_error(Jets::Error, /scaling_config/)
    end
    expect { HardJob.sqs_event("orders", maximum_retry_attempts: 3) }.to raise_error(Jets::Error, /maximum_retry_attempts/)
    expect { HardJob.dynamodb_event("orders", scaling_config: {}) }.to raise_error(Jets::Error, /scaling_config/)
  end

  it "rejects invalid stream retry limits before exporting the job" do
    {
      maximum_record_age_in_seconds: [-2, 0, 59, 60.5, 604_801],
      maximum_retry_attempts: [-2, 10_001, "3"],
      parallelization_factor: [0, 11],
      bisect_batch_on_function_error: [nil, "false", 1]
    }.each do |key, values|
      values.each do |value|
        expect { HardJob.dynamodb_event("orders", key => value) }.to raise_error(Jets::Error, /#{key}/)
      end
    end
  end

  it "keeps mapping policies on the intended job method and out of mapping properties" do
    stub_const("WorkerJob", Class.new(Jets::Job::Base))
    WorkerJob.class_eval do
      iam_policy "s3:GetObject"
      sqs_event "orders", iam_policy: ["s3:PutObject"], enabled: false
      def import
      end

      kinesis_event "orders", iam_policy: "s3:ListBucket"
      def read
      end

      dynamodb_event "orders"
      def monitor
      end
    end
    jobs = WorkerJob.all_public_definitions
    expect(jobs.fetch(:import).properties.fetch(:iam_policy)).to eq(%w[s3:GetObject s3:PutObject])
    expect(jobs.fetch(:import).events).to eq([{type: "sqs", enabled: false, queue: {mode: "existing", name: "orders"}}])
    expect(jobs.fetch(:read).properties.fetch(:iam_policy)).to eq(["s3:ListBucket"])
    expect(jobs.fetch(:monitor).properties).not_to have_key(:iam_policy)
  end

  describe "sns_event" do
    it "keeps the subscription redrive queue separate from the function dead letter target" do
      arn = "arn:aws:sqs:us-west-2:123456789012:orders-dlq"
      job = Class.new(Jets::Job::Base) do
        sns_event "orders", redrive_policy: {dead_letter_target_arn: arn}
        def deliver
        end

        sns_event "orders", RedrivePolicy: {"deadLetterTargetArn" => arn}
        def audit
        end
      end
      jobs = job.all_public_definitions
      expect(jobs.fetch(:deliver).events).to eq([{type: "sns", topic: {mode: "existing", name: "orders"}, redrive_queue_arn: arn}])
      expect(jobs.fetch(:audit).events).to eq(jobs.fetch(:deliver).events)
      [nil, {}, {dead_letter_target_arn: "#{arn}.fifo"}, {deadLetterTargetArn: arn, dead_letter_target_arn: arn}].each do |policy|
        expect { HardJob.sns_event("orders", redrive_policy: policy) }.to raise_error(Jets::Error, /redrive_policy/)
      end
    end

    it "accepts a display name only when generating the topic" do
      stub_const("TopicJob", Class.new(Jets::Job::Base))
      TopicJob.class_eval do
        sns_event :generate_topic, topic_properties: {DisplayName: "Orders"}, filter_policy: {store: "north"}
        def send_order
        end
      end
      expect(TopicJob.all_public_definitions.fetch(:send_order).events).to eq([{type: "sns",
                                                                                topic: {mode: "create", display_name: "Orders"}, filter_policy: {"store" => ["north"]}}])
      [nil, {unknown: "name"}, {display_name: " "}, {display_name: "x" * 101},
        {display_name: "a", DisplayName: "b"}, {display_name: "{{resolve:ssm:x}}"}].each do |props|
        expect { HardJob.sns_event(:generate_topic, topic_properties: props) }.to raise_error(Jets::Error, /display_name/)
      end
      expect { HardJob.sns_event(:generate_topic, BatchSize: 10) }.to raise_error(Jets::Error, /batch_size.*sqs_event/)
    end

    it "keeps the encryption key on the generated topic" do
      stub_const("SecureJob", Class.new(Jets::Job::Base))
      SecureJob.class_eval do
        sns_event :generate_topic, topic_properties: {KmsMasterKeyId: "alias/orders"}
        def deliver
        end
      end
      expect(SecureJob.all_public_definitions.fetch(:deliver).events).to eq([
        {type: "sns", topic: {mode: "create", kms_master_key_id: "alias/orders"}}
      ])
      [{kms_master_key_id: ""}, {kms_master_key_id: "alias/jobs", KmsMasterKeyId: "alias/other"},
        {kms_master_key_id: "{{resolve:ssm:x}}"}].each do |props|
        expect { HardJob.sns_event(:generate_topic, topic_properties: props) }.to raise_error(Jets::Error, /kms_master_key_id/)
      end
    end

    it "exports topic references and exact attribute filters without looking up AWS" do
      stub_const("MessengerJob", Class.new(Jets::Job::Base))
      MessengerJob.class_eval do
        sns_event :generate_topic
        def publish
        end

        sns_event "orders", filter_policy: {:store_id => "west", "state" => ["new", "paid"]}
        def deliver
        end

        sns_event "arn:aws:sns:us-west-2:123456789012:alerts"
        def alert
        end

        def other
        end
      end
      jobs = MessengerJob.all_public_definitions
      expect(jobs.fetch(:publish).events).to eq([{type: "sns", topic: {mode: "create"}}])
      expect(jobs.fetch(:deliver).events).to eq([{type: "sns", topic: {mode: "existing", name: "orders"},
                                                  filter_policy: {"store_id" => ["west"], "state" => ["new", "paid"]}}])
      expect(jobs.fetch(:alert).events.first[:topic]).to eq(mode: "existing", arn: "arn:aws:sns:us-west-2:123456789012:alerts")
      expect(jobs.fetch(:other).events).to be_empty
    end

    it "keeps body keys literal and applies the scope only to the next method" do
      stub_const("ReceiptJob", Class.new(Jets::Job::Base))
      ReceiptJob.class_eval do
        sns_event "orders", FilterPolicyScope: "MessageBody",
          FilterPolicy: {order: {:store_id => "west", "State" => ["new", "paid"]}}
        def deliver
        end

        sns_event :generate_topic, filter_policy_scope: "MessageAttributes"
        def publish
        end

        sns_event "returns"
        def refund
        end
      end
      jobs = ReceiptJob.all_public_definitions
      expected = {
        type: "sns", topic: {mode: "existing", name: "orders"},
        filter_policy_scope: "MessageBody", filter_policy: {"order" => {"store_id" => ["west"], "State" => ["new", "paid"]}}
      }
      expect(jobs.fetch(:deliver).events).to eq([expected])
      expect(jobs.fetch(:publish).events).to eq([{type: "sns", topic: {mode: "create"}, filter_policy_scope: "MessageAttributes"}])
      expect(jobs.fetch(:refund).events).to eq([{type: "sns", topic: {mode: "existing", name: "returns"}}])
    end

    it "normalizes SNS operators without changing the attribute names" do
      stub_const("ShippingJob", Class.new(Jets::Job::Base))
      ShippingJob.class_eval do
        sns_event "orders", filter_policy: {
          store_id: ["west", {prefix: "west-"}], state: [{equals_ignore_case: "paid"}],
          file: [{"suffix" => ".csv"}], channel: [{anything_but: {prefix: "test-"}}],
          archived: [{exists: false}]
        }
        def deliver
        end
      end
      expect(ShippingJob.all_public_definitions.fetch(:deliver).events.first.fetch(:filter_policy)).to eq(
        "store_id" => ["west", {"prefix" => "west-"}], "state" => [{"equals-ignore-case" => "paid"}],
        "file" => [{"suffix" => ".csv"}], "channel" => [{"anything-but" => {"prefix" => "test-"}}],
        "archived" => [{"exists" => false}]
      )
    end

    it "rejects malformed or unsupported SNS matches" do
      [{exists: "false"}, {anything_but: []}, {anything_but: ["x", nil]}, {prefix: nil},
        {anything_but: {suffix: "{{resolve:ssm:key}}"}}, {anything_but: {exists: false}},
        {prefix: {equals_ignore_case: "west"}}, {typo: "x"}, {suffix: ".csv", prefix: "x"}].each do |match|
        expect { HardJob.sns_event("orders", filter_policy: {store: [match]}) }.to raise_error(Jets::Error, /filter_policy/)
      end
    end

    it "counts leaf keys and weighted combinations across the entire message" do
      stub_const("BodyJob", Class.new(Jets::Job::Base))
      filter = ->(policy) { BodyJob.sns_event("orders", filter_policy_scope: "MessageBody", filter_policy: policy) }
      values = (1..15).map(&:to_s)
      expect { filter.call({order: {id: values}, store: values.first(5)}) }.not_to raise_error
      expect { filter.call({order: {id: values}, store: values.first(6)}) }.to raise_error(Jets::Error, /150/)
      expect { filter.call({a: {b: "1", c: "2", d: "3"}, e: {f: "4", g: "5", h: "6"}}) }.to raise_error(Jets::Error, /5 fields/)
      [{}, {Ref: "x"}, {state: [{prefix: ""}]}, {state: "{{resolve:ssm:x}}"}, {:a => "b", "a" => "c"}].each do |nested|
        expect { filter.call({order: nested}) }.to raise_error(Jets::Error, /filter_policy/)
      end
    end

    it "requires an explicit body scope to nest a filter" do
      [nil, "", "body", :MessageBody].each do |scope|
        expect { HardJob.sns_event("orders", filter_policy_scope: scope) }.to raise_error(Jets::Error, /filter_policy_scope/)
      end
      [{}, {filter_policy_scope: "MessageAttributes"}].each do |opts|
        expect { HardJob.sns_event("orders", **opts, filter_policy: {order: {id: "x"}}) }.to raise_error(Jets::Error, /MessageBody/)
      end
    end

    it "rejects legacy options, unsupported topics and invalid filters instead of widening delivery" do
      [:typo, "orders.fifo", "!Ref Topic", "*", "x" * 257, "arn:aws:sqs:us-west-2:123456789012:q"].each do |topic|
        expect { HardJob.sns_event(topic) }.to raise_error(Jets::Error, /standard SNS/)
      end
      [{enabled: false}, {topic_properties: {}}, {raw_message_delivery: true}, {batch_size: 10}].each do |options|
        expect { HardJob.sns_event("orders", options) }.to raise_error(Jets::Error, /sns_event/)
      end
      [nil, {}, {store: []}, {"Ref" => "x"}, {store: [{prefix: "x", suffix: "y"}]}, {:x => "a", "x" => "b"},
        {a: ["x"] * 15, b: ["y"] * 11}].each do |policy|
        expect { HardJob.sns_event("orders", filter_policy: policy) }.to raise_error(Jets::Error, /filter_policy/)
      end
    end
  end

  describe "rule_event" do
    it "exports CloudTrail keys and leaves quoted fields and later methods alone" do
      stub_const("AuditJob", Class.new(Jets::Job::Base))
      AuditJob.class_eval do
        rule_event detail_type: ["AWS API Call via CloudTrail"], description: "Track changes",
          detail: {:event_source => ["ec2.amazonaws.com"], :user_identity => {type: ["Root"]}, "app_key" => ["a"]},
          enabled: false
        def log
        end

        def other
        end
      end
      jobs = AuditJob.all_public_definitions
      expect(jobs.fetch(:log).events).to eq([{
        type: "rule", enabled: false, description: "Track changes",
        pattern: {"detail-type" => ["AWS API Call via CloudTrail"], "detail" => {
          "eventSource" => ["ec2.amazonaws.com"], "userIdentity" => {"type" => ["Root"]}, "app_key" => ["a"]
        }}
      }])
      expect(jobs.fetch(:other).events).to be_empty
    end

    it "preserves selected pattern fields and normalizes comparison operators" do
      stub_const("ObserveJob", Class.new(Jets::Job::Base))
      ObserveJob.class_eval do
        rule_event event_pattern: {source: ["orders.app"]}
        rule_event detail: {event_name: [{prefix: "Stop"}], urgent: [{exists: false}]}
        rule_event EventPattern: {:resources => [{suffix: ".txt"}], "detail-type" => [{equals_ignore_case: "Update"}]}
        rule_event source: [{anything_but: ["orders.test", "orders.demo"]}], enabled: false
        def record
        end
      end
      events = ObserveJob.all_public_definitions.fetch(:record).events
      expect(events.map { |event| event.fetch(:pattern) }).to eq([
        {"source" => ["orders.app"]},
        {"detail" => {"eventName" => [{"prefix" => "Stop"}], "urgent" => [{"exists" => false}]}},
        {"resources" => [{"suffix" => ".txt"}], "detail-type" => [{"equals-ignore-case" => "Update"}]},
        {"source" => [{"anything-but" => ["orders.test", "orders.demo"]}]}
      ])
      expect(events.last.fetch(:enabled)).to be(false)
    end

    it "preserves nested string comparisons without changing literal keys" do
      stub_const("ObserveJob", Class.new(Jets::Job::Base))
      ObserveJob.class_eval do
        rule_event detail: {
          "store_id" => [{prefix: {equals_ignore_case: "west-"}}],
          "file" => [{suffix: {"equals-ignore-case" => ".csv"}}],
          "state" => [{anything_but: {equals_ignore_case: ["draft", "cancelled"]}}],
          "path" => [{anything_but: {prefix: "test/"}}]
        }
        def record
        end
      end
      event = ObserveJob.all_public_definitions.fetch(:record).events.fetch(0)
      expect(event.dig(:pattern, "detail")).to eq({
        "store_id" => [{"prefix" => {"equals-ignore-case" => "west-"}}],
        "file" => [{"suffix" => {"equals-ignore-case" => ".csv"}}],
        "state" => [{"anything-but" => {"equals-ignore-case" => ["draft", "cancelled"]}}],
        "path" => [{"anything-but" => {"prefix" => "test/"}}]
      })
    end

    it "rejects unsupported properties and ambiguous patterns before export" do
      [{detail: {}}, {detail: {state: "stopping"}}, {source: []}, {description: "a" * 513},
        {detail: {:event_name => ["first"], "eventName" => ["second"]}}, {targets: []},
        {detail: {"Fn::Sub" => ["bad"]}}, {detail: {state: [{prefix: ""}]}}].each do |opts|
        expect { HardJob.rule_event(**opts, detail_type: ["Change"]) }.to raise_error(Jets::Error, /rule_event/)
      end
      [{}, {event_pattern: {}}, {description: "Missing pattern"}, {resources: []}, {account: ["a"]},
        {region: ["us-east-1"]}, {source: ["{{resolve:ssm:name}}"]}, {detail_type: nil}].each do |options|
        expect { HardJob.rule_event(options) }.to raise_error(Jets::Error, /rule_event/)
      end
      [{exists: "false"}, {anything_but: []}, {prefix: "a", suffix: "b"}, {unknown: "field"},
        {prefix: {equals_ignore_case: ["west"]}}, {suffix: {prefix: "x"}},
        {anything_but: {prefix: []}}, {anything_but: {suffix: ["x", nil]}},
        {anything_but: {equals_ignore_case: "{{resolve:ssm:name}}"}},
        {anything_but: {suffix: "x", prefix: "y"}}, {anything_but: {exists: false}},
        {suffix: "{{resolve:ssm:name}}"}, {equals_ignore_case: 1}, {anything_but: ["x", nil]}].each do |match|
        expect { HardJob.rule_event(detail: {state: [match]}) }.to raise_error(Jets::Error, /rule_event/)
      end
    end
  end

  describe "s3_event" do
    it "keeps object filters and paused state on the selected function" do
      stub_const("PhotoJob", Class.new(Jets::Job::Base))
      PhotoJob.class_eval do
        s3_event "uploads", prefix: "images/", suffix: ".png", enabled: false,
          events: %w[s3:ObjectCreated:Put s3:ObjectCreated:CompleteMultipartUpload]
        def resize
        end
        s3_event "uploads", via: :eventbridge
        def audit
        end
      end
      definitions = PhotoJob.all_public_definitions
      original = {type: "s3_object_created", bucket: "uploads"}
      expect(definitions.fetch(:audit).events).to eq([original])
      expect(definitions.fetch(:resize).events).to eq([original.merge(enabled: false,
        s3_filters: [{prefix: "images/", suffix: ".png", reasons: %w[PutObject CompleteMultipartUpload]}])])
    end

    it "rejects a typo or unsupported source instead of subscribing to all uploads" do
      [{prefix: ""}, {suffix: nil}, {prefix: "images/*"}, {prefix: "a" * 1025}, {prefix: "{{resolve:ssm:key}}"},
        {events: []}, {events: ["s3:ObjectRemoved:Typo"]}, {events: ["s3:ObjectRemoved:*", "s3:ObjectRemoved:Delete"]}, {events: ["s3:ObjectCreated:*", "s3:ObjectCreated:Put"]},
        {prefix: "images/", Prefix: "files/"}, {filter: "images/"}, {sns_subscription_properties: {}}].each do |opts|
        expect { HardJob.s3_event("uploads", via: :eventbridge, **opts) }.to raise_error(Jets::Error)
      end
    end

    it "uses the same EventBridge rule with or without the explicit option" do
      job = Class.new(Jets::Job::Base) do
        s3_event "uploads"
        def implicit
        end

        s3_event "uploads", via: :eventbridge
        def explicit
        end
      end
      definitions = job.all_public_definitions
      expect(definitions.fetch(:implicit).events).to eq(definitions.fetch(:explicit).events)
    end

    it "rejects other delivery routes and legacy SNS settings" do
      [:sns, nil, false, :typo].each do |route|
        expect { HardJob.s3_event("uploads", via: route) }.to raise_error(Jets::Error, /EventBridge/)
      end
      expect { HardJob.s3_event("uploads", sns_subscription_properties: {}) }.to raise_error(Jets::Error)
    end

    it "reads EventBridge uploads with the same helper keys and keeps the original event" do
      payload = {
        :source => "aws.s3", "detail-type" => "Object Created",
        :time => "2026-12-17T00:00:00Z", :region => "us-west-2",
        :detail => {reason: "PutObject", bucket: {name: "uploads"},
                    object: {:key => "orders/a+b c.csv", :size => 12, :etag => "abc", "version-id" => "2"}}
      }
      job = HardJob.new(payload, {}, :dig)
      expect(job.s3_events?).to be true
      record = job.s3_events.fetch(0)
      expect(record[:eventName]).to eq("ObjectCreated:Put")
      expect(record.dig(:s3, :bucket, :name)).to eq("uploads")
      expect(job.s3_objects.first.values_at(:key, :size, :eTag, :versionId)).to eq(["orders/a+b c.csv", 12, "abc", "2"])
      expect(job.event.dig(:detail, :object, :etag)).to eq("abc")
      expect(job.event.dig(:detail, :object, "version-id")).to eq("2")
      expect(HardJob.new(payload.merge("detail-type" => "Object Deleted"), {}, :dig).s3_objects?).to be false
      expect(HardJob.new(payload.merge(source: "other"), {}, :dig).s3_events?).to be false
    end

    it "distinguishes permanent deletes from markers and excludes lifecycle expiration" do
      detail = {reason: "DeleteObject", bucket: {name: "uploads"}, object: {:key => "orders/a.csv", "version-id" => "7"}}
      event = {:source => "aws.s3", "detail-type" => "Object Deleted", :detail => detail}
      {"Permanently Deleted" => "Delete", "Delete Marker Created" => "DeleteMarkerCreated"}.each do |type, name|
        detail["deletion-type"] = type
        job = HardJob.new(event, {}, :dig)
        expect(job.s3_events.first[:eventName]).to eq("ObjectRemoved:#{name}")
        expect(job.s3_objects.first.values_at(:key, :versionId)).to eq(["orders/a.csv", "7"])
        expect(job.event.dig(:detail, :object, "version-id")).to eq("7")
      end
      detail[:reason] = "Lifecycle Expiration"
      expect(HardJob.new(event, {}, :dig).s3_events).to be_empty
    end

    context "s3 upload" do
      it "s3_events" do
        event = json_file("spec/fixtures/dumps/sns/s3_upload.json")
        job = HardJob.new(event, {}, :dig)
        expect(job.s3_events.first).to include("eventName")
        expect(job.s3_events.first[:eventName]).to eq "ObjectCreated:Put"
        expect(job.s3_events?).to eq true

        expect(job.s3_objects.first.key?("key")).to be true
        expect(job.s3_objects.first[:key]).to eq "myfolder/subfolder/test.txt"
        expect(job.s3_objects?).to eq true
      end
    end
  end

  context "sns_event" do
    it "sns_events" do
      event = json_file("spec/fixtures/dumps/sns/sns_event.json")
      job = HardJob.new(event, {}, :dig)
      expect(job.sns_events.first.key?("body")).to be true
      expect(job.sns_events.first[:body]).to eq "This is a sns hard job"
    end
  end

  context "sqs_event" do
    it "keeps JSON fields as data and preserves nested indifferent access in batch order" do
      bodies = [42, 43].map { |id| {"body" => JSON.generate(json_class: "Example", order: {id: id})} }
      job = HardJob.new({"Records" => bodies}, {}, :dig)
      expect(job.sqs_event_payloads.map { |item| item.dig(:order, "id") }).to eq([42, 43])
      expect(job.sqs_events.first[:json_class]).to eq("Example")
    end

    it "identifies a bad record without treating it as an empty order or logging the body" do
      [nil, "", "null", "false", "123", "[]", '"sample"', "{private-marker"].each do |body|
        records = [{"body" => "{}"}, body.nil? ? {} : {"body" => body}]
        job = HardJob.new({"Records" => records}, {}, :dig)
        expect { job.sqs_events }.to raise_error(JSON::ParserError) do |error|
          expect(error.message).to eq("sqs_events expects a JSON object in Records[1].body")
          expect(error.cause).to be_nil
        end
      end
    end

    it "sqs_events" do
      event = json_file("spec/fixtures/dumps/sqs/sqs_event.json")
      job = HardJob.new(event, {}, :dig)
      expect(job.sqs_events.first.key?("message")).to be true
      expect(job.sqs_events.first[:message]).to eq "This is a hard job"
    end
  end

  context "cloudwatch log event" do
    it "rejects a malformed batch without logging its contents" do
      ["null", "{private-marker"].each do |body|
        event = {"awslogs" => {"data" => Base64.strict_encode64(Zlib.gzip(body))}}
        expect { HardJob.new(event, {}, :dig).log_event }.to raise_error(JSON::ParserError) do |error|
          expect(error.message).to eq("log_event expects a JSON object in the decoded awslogs.data")
          expect(error.cause).to be_nil
        end
      end
    end

    it "log_event" do
      event = json_file("spec/fixtures/dumps/logs/log_event.json")
      job = HardJob.new(event, {}, :dig)
      # uncomment to debug
      # puts JSON.pretty_generate(job.event)
      # puts JSON.pretty_generate(job.log_event)

      data = job.log_event
      expect(data["messageType"]).to eq "DATA_MESSAGE"
      expect(data.key?("logEvents")).to be true
    end
  end

  context "kinesis log event" do
    it "kinesis_data" do
      event = json_file("spec/fixtures/dumps/kinesis/records.json")
      job = HardJob.new(event, {}, :dig)
      # uncomment to debug
      # puts JSON.pretty_generate(job.event)
      # puts JSON.pretty_generate(job.kinesis_data)

      expect(job.event.key?("Records")).to be true
      expect(job.kinesis_data).to eq(["hello world", "hello world", "hello world"])
    end
  end
end
