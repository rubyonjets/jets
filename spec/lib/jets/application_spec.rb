describe Jets::Application do
  context "Jets.application" do
    let(:app) do
      Jets.application
    end

    describe "configure" do
      it "should assign config values" do
        app.configure do
          config.test1 = "value1"
          config.test2 = "value2"
        end
        expect(Jets.config.test1).to eq("value1")
        expect(Jets.config.test2).to eq("value2")
      end
    end
  end

  context "Jets.application loaded with defaults" do
    let(:app) { Jets.application }
    let(:config) { app.config }

    it "should assign function properties" do
      allow(config).to receive(:function).and_return(config.function.dup)
      properties = {dead_letter_queue: {target_arn: "arn"}}
      app.configure do
        config.function.properties = properties
      end
      # pp config.function.properties.to_h
      expect(config.function.properties.to_h).to eq properties
    end

    it "should have defaults" do
      expect(config.function).to be_a(ActiveSupport::OrderedOptions)
      expect(config.function.timeout).to eq 30
      expect(config.function.memory_size).to eq 1536
    end

    it "should have a default time zone defined" do
      expect(config.time_zone).to eq "UTC"
      expect(Time.zone).to eq Time.find_zone!("UTC")
    end

    it "routes should be loaded" do
      route_set = app.routes
      expect(route_set).to be_a(Jets::Router::RouteSet)
      expect(route_set.routes).not_to be_empty
    end

    it "Rails constant should not be defined" do
      expect { Rails }.to raise_error(NameError)
    end

    it "distinguishes an explicit empty default policy from generated permissions" do
      settings = config.dup
      expect(settings.default_iam_policy).to be_nil
      settings.default_iam_policy = []
      expect(settings.default_iam_policy).to eq([])
      expect { settings.default_iam_policy = nil }.to raise_error(Jets::Error, /default_iam_policy/)
      expect { settings.managed_policy_definitions = [] }.to output(/ignores config.managed_policy_definitions/).to_stderr
      expect { settings.managed_policy_definitions << :policy }.to raise_error(Jets::Error, /managed_iam_policy/)
      expect { settings.managed_policy_definitions = [:policy] }.to raise_error(Jets::Error, /managed_iam_policy/)
      expect { Jets::Application::Configuration.default_iam_policy }.to raise_error(Jets::Error, /IAM roles/)
    end

    it "combines shorthand, mixed-case statements and full policy documents" do
      condition = {"StringEquals" => {"s3:ExistingObjectTag/Team" => "Finance"}}
      statements = Jets::AppDefinition::Permissions.statements([
        "s3", "sns:Publish", "s3",
        {version: "2012-10-17", statement: [
          {effect: "Deny", Action: "s3:GetObject", Resource: "*", condition: condition}
        ]}
      ], "worker")
      expect(statements).to eq([
        {"Action" => ["s3:*"], "Resource" => "*", "Effect" => "Allow"},
        {"Action" => ["sns:Publish"], "Resource" => "*", "Effect" => "Allow"},
        {"Action" => "s3:GetObject", "Resource" => "*", "Effect" => "Deny", "Condition" => condition}
      ])
      [{Effect: "Deny", effect: "Allow"}, {Version: "2012-10-17"}, {principal: "*"}].each do |bad|
        expect { Jets::AppDefinition::Permissions.statements(bad, "worker") }.to raise_error(Jets::Error)
      end
    end
  end

  context "database configurations" do
    let(:app) { Jets.application }

    it "standard single database config" do
      configurations = app.config.load_database_yaml
      config = configurations[Jets.env] # the test environment
      expect(config["adapter"]).to eq "mysql2"
    end

    # old spec - unsure how to test multiple databases config. comment out for now
    # it "standard multiple database config" do
    #   configurations = app.load_db_config("spec/fixtures/db_configs/database.multi.yml")
    #   hash_configs = configurations.configs_for(env_name: Jets.env, include_replicas: true)
    #   spec_names = hash_configs.map { |h| h.spec_name }
    #   expect(spec_names).to eq ["primary", "primary_replica", "animals", "animals_replica"]
    # end
  end

  context "custom initializers" do
    it "should load in order" do
      expect(JETS_TEST_INITIALIZER_ONE_TIME).to be < JETS_TEST_INITIALIZER_TWO_TIME
    end
  end
end
