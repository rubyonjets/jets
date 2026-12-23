# frozen_string_literal: true

require "base64"

class Jets::ApplicationController < Jets::Controller::Base # :nodoc:
  prepend_view_path File.expand_path("../../../app/views", __dir__)
  layout "application"

  before_action :disable_content_security_policy_nonce!

  content_security_policy do |policy|
    policy.script_src :self, :unsafe_inline
    policy.style_src :self, :unsafe_inline
  end

  # Keep the built-in pages independent of the app's asset pipeline.
  def self.logo
    @logo ||= Base64.strict_encode64(File.binread(File.expand_path("../../assets/images/jets-logo-full.png", __dir__))).freeze
  end

  private

  def require_local!
    unless local_request?
      render html: "<p>For security purposes, this information is only available to local requests.</p>".html_safe, status: :forbidden
    end
  end

  def local_request?
    Jets.application.config.consider_all_requests_local || request.local?
  end

  def disable_content_security_policy_nonce!
    request.content_security_policy_nonce_generator = nil
  end
end
