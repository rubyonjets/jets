describe Jets::AppDefinition do
  def validate
    described_class.new.send(:validate_configuration!)
  end

  it "lets Jets 5 job apps disable prewarming without blocking boot" do
    expect { Jets.config.prewarm.enable = false }.to output(/Jets 7 ignores config\.prewarm\.enable = false/).to_stderr
    expect { validate }.not_to output.to_stderr
  end

  it "does not silently drop a request to enable prewarming" do
    expect { Jets.config.prewarm.enable = true }.to raise_error(Jets::Error, /does not support prewarming/)
  end

  it "requires explicit disabling for legacy prewarm tuning in either order" do
    prewarm = Jets.config.prewarm.class.new
    expect { prewarm.rate = "30 minutes" }.to output(/prewarm.rate/).to_stderr
    expect { prewarm.validate! }.to raise_error(Jets::Error, /prewarming/)
    expect { prewarm.enable = false }.to output(/prewarm.enable/).to_stderr
    expect { prewarm.public_ratio = 3 }.to output(/prewarm.public_ratio/).to_stderr
    expect { prewarm.validate! }.not_to raise_error
  end

  it "ignores only disabled legacy Ruby checks" do
    expect { Jets.config.ruby.check = false }.to output(/runtime checks still apply/).to_stderr
    expect { Jets.config.ruby.check = true }.to raise_error(Jets::Error)
  end

  it "allows only disabled function CORS and the old default route layout" do
    function = Jets.config.function.deep_dup
    cfn = Jets.config.cfn.deep_dup
    allow(Jets.config).to receive(:function).and_return(function)
    allow(Jets.config).to receive(:cfn).and_return(cfn)
    function.cors = false
    cfn.build.routes = "one_apigw_method_for_all_routes"
    expect { validate }.to output(/function.cors.*build.routes/m).to_stderr
    expect(function.cors).to be(false)
    expect(cfn.build.routes).to eq("one_apigw_method_for_all_routes")
    function.cors = true
    expect { validate }.to raise_error(Jets::Error, /cors/)
    function.delete(:cors)
    cfn.build.routes = "one_apigw_method_per_route"
    expect { validate }.to raise_error(Jets::Error, /build.routes/)
  end

  it "warns about a prebundle copy without printing file paths" do
    allow(Jets.config.build).to receive(:prebundle_copy).and_return(["private/file"])
    expect { validate }.to output(/config\.build\.prebundle_copy/).to_stderr
    expect { validate }.not_to output(/private/).to_stderr
  end

  it "warns about staggered deployment" do
    allow(Jets.config.deploy.stagger).to receive(:enabled).and_return(true)
    expect { validate }.to output(/config\.deploy\.stagger\.enabled/).to_stderr
  end

  it "does not warn for default settings" do
    expect { validate }.not_to output.to_stderr
  end
end
