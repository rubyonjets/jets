describe Jets::ResourceDsl do
  it "keeps forward references and property casing across all three forms" do
    inputs = [
      [{OwnerTopic: {Type: "AWS::SNS::Topic", Properties: {DisplayName: Jets::Stack.ref(:team)}}}],
      [:owner_topic, {type: "AWS::SNS::Topic", properties: {display_name: Jets::Stack.ref(:team)}}],
      [:owner_topic, "AWS::SNS::Topic", {display_name: Jets::Stack.ref(:team)}]
    ]
    inputs.each do |args|
      expect(described_class.declaration(:resource, args)).to eq(
        ["OwnerTopic", {"Type" => "AWS::SNS::Topic", "Properties" => {"DisplayName" => {"Ref" => "Team"}}}]
      )
    end
  end

  it "keeps SNS filter fields and operators separate from CloudFormation property names" do
    filter = {:order_status => ["paid"], "OrderStatus" => ["ready"], :order => {store_id: [{prefix: "west"}]}}
    expected = {"order_status" => ["paid"], "OrderStatus" => ["ready"], "order" => {"store_id" => [{"prefix" => "west"}]}}
    [
      [:alerts, "AWS::SNS::Subscription", {filter_policy_scope: "MessageBody", filter_policy: filter}],
      [:alerts, {Type: "AWS::SNS::Subscription", Properties: {FilterPolicyScope: "MessageBody", FilterPolicy: filter}}]
    ].each do |args|
      _, resource = described_class.declaration(:resource, args)
      expect(resource.fetch("Properties")).to eq("FilterPolicyScope" => "MessageBody", "FilterPolicy" => expected)
    end
  end

  it "preserves literal EventBridge detail keys alongside Ruby shorthand" do
    pattern = {detail_type: ["Order"], detail: {"order_status" => ["paid"], :user_identity => {"VIP" => [{exists: false}]}}}
    _, rule = described_class.declaration(:resource, [:orders, "AWS::Events::Rule", {event_pattern: pattern}])
    expect(rule.dig("Properties", "EventPattern")).to eq(
      "detail-type" => ["Order"], "detail" => {"order_status" => ["paid"], "userIdentity" => {"VIP" => [{"exists" => false}]}}
    )
  end

  it "preserves logical names and attribute spelling in references" do
    expect(Jets::Stack.get_att("my_queue.arn")).to eq("Fn::GetAtt" => ["MyQueue", "Arn"])
    expect(Jets::Stack.get_att("Bucket", "Outputs.Original", autoformat: false)).to eq("Fn::GetAtt" => ["Bucket", "Outputs.Original"])
    expect(Jets::Stack.sub("${AWS::Region}")).to eq("Fn::Sub" => "${AWS::Region}")
    expect(described_class.declaration(:output, [:queue_url])).to eq(["QueueUrl", {"Value" => {"Ref" => "QueueUrl"}}])
  end

  it "rejects malformed or duplicate declarations before serializing them" do
    [[:name], [:name, "AWS::SQS::Queue", nil], [:name, {type: "a", Type: "b"}],
      [{First: {}, Second: {}}], ["Bad-Id", "AWS::SQS::Queue"]].each do |args|
      expect { described_class.declaration(:resource, args) }.to raise_error(Jets::Error)
    end
  end
end

describe Jets::Job::Dsl::AssociatedResources do
  it "keeps custom resources on one inherited method and restores rule defaults" do
    parent = stub_const("ReportsJob", Class.new(ApplicationJob))
    parent.class_eval do
      associated_resources :local, "AWS::SNS::Topic", display_name: sub("Report-${AWS::Region}")
      env TOPIC: ref(:local)
      def deliver
      end

      with_fresh_properties do
        associated_props State: "ENABLED"
      end
      associated_props schedule_expression: "rate(8 hours)", state: "DISABLED"
      associated_props event_pattern: {detail: {"order_status" => ["paid"]}}
      def poll
      end

      def idle
      end
    end
    child = stub_const("WeeklyJob", Class.new(parent))
    jobs = child.all_public_definitions
    expect(jobs[:deliver].namespace).to eq("WeeklyJobDeliver")
    expect(parent.all_public_definitions[:deliver].namespace).to eq("ReportsJobDeliver")
    expect(jobs[:deliver].resources.fetch("Local").dig("Properties", "DisplayName")).to eq("Fn::Sub" => "Report-${AWS::Region}")
    expect(jobs[:poll].resources.keys).to eq(["{namespace}EventsRule"])
    expect(jobs[:poll].resources.values.first["Properties"]).to include("ScheduleExpression" => "rate(8 hours)", "State" => "DISABLED")
    expect(jobs[:poll].resources.values.first.dig("Properties", "EventPattern", "detail")).to eq("order_status" => ["paid"])
    expect(jobs[:idle].resources).to be_empty
  end

  it "rejects duplicate declarations, incomplete forms and controller resources" do
    job = stub_const("ReportsJob", Class.new(ApplicationJob))
    job.resource :queue, "AWS::SQS::Queue"
    expect { job.resource :Queue, "AWS::SNS::Topic" }.to raise_error(Jets::Error, /Duplicate/)
    expect { job.resource :other }.to raise_error(Jets::Error, /resource on ReportsJob/)
    expect { ApplicationController.resource :other, "AWS::SNS::Topic" }.to raise_error(Jets::Error, /cannot deploy/)
  end
end

describe "Job dependencies with class_prefix" do
  it "keeps inherited SQS and SNS output names separate from local dependencies" do
    Dir.mktmpdir do |dir|
      root = Pathname.new(dir)
      allow(Jets).to receive(:root).and_return(root)
      root.join("app/shared/resources").mkpath
      %w[Billing Shipping].each do |group|
        file = root.join("app/shared/resources/#{group.underscore}.rb")
        file.write(<<~RUBY)
          class #{group} < Jets::Stack
            sqs_queue :orders
            sns_topic :paid
          end
        RUBY
        stub_const(group, nil)
        Object.send(:remove_const, group)
        load file.to_s
      end
      parent = stub_const("BillingJob", Class.new(ApplicationJob))
      parent.depends_on :billing, class_prefix: true
      child = stub_const("ParcelJob", Class.new(parent))
      child.class_eval do
        depends_on :shipping

        sqs_event ref(:billing_orders)
        def charge
        end

        sns_event ref(:paid)
        def ship
        end
      end
      jobs = child.all_public_definitions
      expect(jobs[:charge].events.first.dig(:queue, :name)).to eq("SharedBillingOrdersQueue")
      expect(jobs[:ship].events.first.dig(:topic, :name)).to eq("SharedShippingPaidTopic")
      expect(child.shared_stacks).to eq([Billing, Shipping])
      expect { parent.sqs_event(parent.ref(:orders)) }.to raise_error(Jets::Error, /depends_on/)
      expect { parent.depends_on(:shipping, class_prefix: "false") }.to raise_error(Jets::Error, /class_prefix/)
    end
  end
end

describe "Shared Lambda permissions" do
  it "defaults the action only when the caller leaves it out" do
    group = Jets::Stack.clone
    props = {function_name: group.ref(:bob), principal: "events.amazonaws.com",
             source_arn: group.get_att(:daily, :arn)}.freeze
    group.permission :daily_grant, props
    group.permission :custom_grant, props.merge(action: "lambda:GetFunction")
    group.permission :literal_grant, props.merge("Action" => "lambda:InvokeAsync")

    resources = group.declarations.fetch(:resources)
    expect(resources.fetch("DailyGrant")).to eq(
      "Type" => "AWS::Lambda::Permission",
      "Properties" => {"Action" => "lambda:InvokeFunction", "FunctionName" => {"Ref" => "Bob"},
                       "Principal" => "events.amazonaws.com", "SourceArn" => {"Fn::GetAtt" => ["Daily", "Arn"]}}
    )
    expect(resources.dig("CustomGrant", "Properties", "Action")).to eq("lambda:GetFunction")
    expect(resources.dig("LiteralGrant", "Properties", "Action")).to eq("lambda:InvokeAsync")
    expect(group.logical_id(:bob_target)).to eq("BobTarget")
  end
end
