# frozen_string_literal: true

class Jets::WelcomeController < Jets::ApplicationController # :nodoc:
  skip_forgery_protection
  layout false

  def index
    @on_lambda = ENV["AWS_LAMBDA_FUNCTION_NAME"].present?
    @show_info = Jets.development_mode? && !@on_lambda && local_request?
  end
end
