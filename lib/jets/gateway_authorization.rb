# Jets 5 could attach access controls to controllers, individual routes and
# resource groups. A Function URL cannot carry over any of those settings.
module Jets::GatewayAuthorization
  OPTIONS = %w[authorizer authorization_type authorization_scopes api_key_required].freeze

  def self.check!(options)
    key = options.each_key.find { |name| OPTIONS.include?(name.to_s) }
    unsupported!(key) if key
  end

  def self.unsupported!(key)
    raise Jets::Error, "Jets 7 Lambda Function URLs cannot enforce API Gateway #{key}. " \
      "Move authorization into your app and test it before deploying."
  end
end
