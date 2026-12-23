require "spec_helper"

RSpec.describe "Health check" do
  it "serves GET /up through the Function URL" do
    event = {
      "version" => "2.0", "rawPath" => "/up",
      "headers" => {"host" => "localhost"},
      "requestContext" => {"http" => {"method" => "GET", "sourceIp" => "127.0.0.1"}}
    }
    result = Jets::Controller::FunctionUrl.new.call(event, {})
    expect(result.fetch(:statusCode)).to eq(200)
  end
end
