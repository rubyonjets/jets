require "base64"
require "stringio"

module Jets::Controller
  # Lambda Function URLs use payload format 2.0. Let the normal Rack stack
  # handle routing, middleware, constraints and controller dispatch.
  class FunctionUrl
    def initialize(app = Jets.application, cloudfront: Jets.config.cloudfront[:enabled])
      @app = app
      @cloudfront = cloudfront
    end

    def call(event, context)
      status, headers, body = @app.call(rack_env(event, context))
      response(status, headers, body)
    ensure
      body.close if body.respond_to?(:close)
    end

    private

    # CloudFront signs the origin request with its own Authorization and
    # Host. Only expose viewer credentials to app authentication.
    def restore_viewer_headers(headers)
      headers.delete_if do |key, _|
        key.include?("_") && %w[x-forwarded-host x-forwarded-proto x-jets-viewer-authorization].include?(key.tr("_", "-"))
      end
      headers.delete("authorization")
      viewer = headers.delete("x-jets-viewer-authorization")
      headers["authorization"] = viewer if viewer
      headers["host"] = headers["x-forwarded-host"] if headers["x-forwarded-host"]
      headers["x-forwarded-proto"] = "https"
    end

    def rack_env(event, context)
      request = event.fetch("requestContext")
      http = request.fetch("http")
      headers = event.fetch("headers", {}).transform_keys(&:downcase)
      restore_viewer_headers(headers) if @cloudfront
      host = headers["host"] || request.fetch("domainName")
      input = event["body"].to_s
      input = Base64.strict_decode64(input) if event["isBase64Encoded"]
      env = {
        "REQUEST_METHOD" => http.fetch("method"),
        "SCRIPT_NAME" => "",
        "PATH_INFO" => event.fetch("rawPath"),
        "QUERY_STRING" => event.fetch("rawQueryString", ""),
        "SERVER_NAME" => host.split(":").first,
        "SERVER_PORT" => "443",
        "SERVER_PROTOCOL" => http["protocol"] || "HTTP/1.1",
        "REMOTE_ADDR" => http["sourceIp"],
        "HTTP_HOST" => host,
        "rack.version" => Rack::VERSION,
        "rack.url_scheme" => "https",
        "rack.input" => StringIO.new(input.b),
        "rack.errors" => $stderr,
        "rack.multithread" => false,
        "rack.multiprocess" => true,
        "rack.run_once" => false,
        "jets.function_url" => event,
        "jets.context" => context
      }
      headers.each do |name, value|
        key = name.upcase.tr("-", "_")
        key = "HTTP_#{key}" unless %w[CONTENT_TYPE CONTENT_LENGTH].include?(key)
        env[key] = value
      end
      env["CONTENT_LENGTH"] = input.bytesize.to_s if event["body"]
      env["HTTP_COOKIE"] = event["cookies"].join("; ") if event["cookies"]
      env
    end

    def response(status, headers, body)
      result = {statusCode: status.to_i, headers: {}}
      headers.each do |name, values|
        case name.downcase
        when "set-cookie"
          result[:cookies] = Array(values).flat_map { |value| value.split("\n") }
        when "content-length", "transfer-encoding"
          next
        else
          result[:headers][name.downcase] = Array(values).join(", ")
        end
      end
      bytes = String.new(encoding: Encoding::BINARY)
      body.each { |chunk| bytes << chunk.b }
      bytes.force_encoding(Encoding::UTF_8)
      binary = !bytes.valid_encoding? || bytes.include?("\0") || result[:headers]["content-encoding"].present?
      result.merge(body: binary ? Base64.strict_encode64(bytes) : bytes, isBase64Encoded: binary)
    end
  end
end
