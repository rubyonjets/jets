require "rake"
require "tmpdir"

describe "Dynomite migration tasks" do
  around do |example|
    require "dynomite"
    tasks = File.expand_path("lib/jets/tasks/dynamodb.rake")
    saved = ENV.to_h
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        %w[DYNAMODB_ACTION DYNAMODB_TABLE NAME SORT_KEY PARTITION_KEY].each { |key| ENV.delete(key) }
        Rake.with_application do
          load tasks
          example.run
        end
      end
    end
  ensure
    ENV.replace(saved)
  end

  def generate(name, keys = {})
    allow(Dynomite).to receive(:root).and_return(Dir.pwd)
    ENV.update(keys.merge("NAME" => name))
    Rake::Task["dynamodb:generate"].execute
  end

  it "writes a loadable migration for typed keys and protects the version" do
    allow(Time).to receive(:now).and_return(Time.utc(2026, 12, 19))
    generate("create_products", "PARTITION_KEY" => "id:number", "SORT_KEY" => "sku:string")
    path = "dynamodb/migrate/20261219000000-create_products.rb"
    code = File.read(path)
    expect(code).to include('t.partition_key "id:number"', '"sku:string"', "t.add_gsi :updated_at")
    expect(Module.new.module_eval(code)).to eq(:up)
    expect { generate("create_orders") }.to raise_error(SystemExit)
    expect(Dir.children("dynamodb/migrate")).to eq([File.basename(path)])
  end

  it "rejects path and Ruby fragments before writing files" do
    expect { generate("create_../orders") }.to raise_error(SystemExit)
    expect { generate("create_orders", "SORT_KEY" => 'sku"') }.to raise_error(SystemExit)
    expect { generate("create_orders", "DYNAMODB_TABLE" => "orders;") }.to raise_error(SystemExit)
    expect(Dir.exist?("dynamodb")).to be(false)
  end

  it "supports a separate migration name and table" do
    generate("by_customer", "DYNAMODB_ACTION" => "update_table", "DYNAMODB_TABLE" => "orders")
    expect(File.read(Dir["dynamodb/migrate/*.rb"].fetch(0))).to include("update_table :orders")
  end
end
