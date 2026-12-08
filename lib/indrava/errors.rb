# frozen_string_literal: true

module Indrava
  class Error < StandardError; end

  # The API refused or failed. `code` is the API's own (`FORBIDDEN`, `PLAN_LIMIT_REACHED`, ...).
  class ApiError < Error
    attr_reader :status, :code, :data, :body, :retry_after

    def initialize(status, body = nil, retry_after: nil)
      parsed = body.is_a?(Hash) ? body : {}
      super(parsed["message"] || "The API answered #{status}")
      @status = status
      @body = body
      @code = parsed["code"]
      @data = parsed["data"]
      @retry_after = retry_after # seconds to wait, on a 429
    end
  end

  class WebhookVerificationError < Error; end
end
