describe Jets::SsmReferences do
  before do
    dir = Dir.mktmpdir
    allow(Jets).to receive(:root).and_return(Pathname(dir))
    allow(Jets::AppDefinition).to receive(:exporting?).and_return(true)
    @files = Jets.root.join("jets/env")
    @files.mkpath
  end

  after do
    FileUtils.remove_entry(@files.dirname.dirname)
  end

  it "selects all active references when no names are given" do
    @files.join("base.ssm").write("DATABASE_URL\nTOKEN=/shared/key\n")
    @files.join("test.ssm").write("TOKEN=/test/key\nMAIL_KEY=/shared/mail\n")
    @files.join("production.ssm").write("PROD_ONLY\n")
    expect(Aws::SSM::Client).not_to receive(:new)
    expect(Jets.ssm).to eq("DATABASE_URL" => "SSM", "TOKEN" => "ssm:/test/key", "MAIL_KEY" => "ssm:/shared/mail")
  end

  it "returns an empty environment when no references are configured" do
    expect(Jets.ssm).to eq({})
  end

  it "selects declared variables with test overriding base without reading AWS" do
    @files.join("base.ssm").write("DATABASE_URL\nTOKEN=/shared/key\nOTHER\n")
    @files.join("test.ssm").write("# Test\nTOKEN = /test/key # sandbox\n")
    expect(Aws::SSM::Client).not_to receive(:new)
    expect(Jets.ssm(:TOKEN, :DATABASE_URL)).to eq("TOKEN" => "ssm:/test/key", "DATABASE_URL" => "SSM")
  end

  it "fails on missing, duplicate and malformed references without echoing input" do
    expect { Jets.ssm(:TOKEN) }.to raise_error(Jets::Error, /Missing/)
    @files.join("base.ssm").write("TOKEN\nTOKEN=/another\n")
    expect { Jets.ssm(:TOKEN) }.to raise_error(Jets::Error, /Duplicate/)
    @files.join("base.ssm").write("TOKEN=private-value\n")
    expect { Jets.ssm(:TOKEN) }.to raise_error(Jets::Error, /\AUse NAME or NAME=\/parameter\/path in jets\/env\/base.ssm:1\.\z/)
  end

  it "does not need deployment files to boot the packaged job" do
    allow(Jets::AppDefinition).to receive(:exporting?).and_return(false)
    expect(Jets::SsmReferences).not_to receive(:read)
    expect(Jets.ssm).to eq({})
    expect(Jets.ssm(:TOKEN)).to eq({})
  end
end
