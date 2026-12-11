# frozen_string_literal: true

require "json"
require "openssl"

module Indrava
  # Verifies a delivery signed with Standard Webhooks.
  module Webhook
    module_function

    # @param secret [String] the endpoint's signing secret (`whsec_...`)
    # @param body [String] the raw request body, not re-serialised JSON
    # @param headers [Hash] the request headers
    # @return [Hash] the parsed event (`"type"` is one of EVENT_TYPES, `"data"` has EVENT_FIELDS[type]); raises WebhookVerificationError otherwise
    def verify(secret, body, headers, tolerance: 300, now: Time.now)
      lower = headers.to_h.transform_keys { |k| k.to_s.downcase.tr("_", "-") }
      id, timestamp, given = %w[webhook-id webhook-timestamp webhook-signature].map { |n| lower[n] }
      raise WebhookVerificationError, "Missing webhook headers" if [id, timestamp, given].any? { |v| v.nil? || v.empty? }
      raise WebhookVerificationError, "Bad timestamp" unless timestamp.match?(/\A\d+\z/)
      raise WebhookVerificationError, "Timestamp outside the tolerance" if (now.to_i - timestamp.to_i).abs > tolerance

      key = secret.delete_prefix("whsec_").unpack1("m")
      expected = OpenSSL::HMAC.digest("SHA256", key, "#{id}.#{timestamp}.#{body}")
      given.split.each do |part| # several are listed while a secret is rotated
        version, value = part.split(",", 2)
        next unless version == "v1" && value

        signature = value.unpack1("m")
        if signature.bytesize == expected.bytesize && OpenSSL.fixed_length_secure_compare(signature, expected)
          return JSON.parse(body)
        end
      end
      raise WebhookVerificationError, "No signature matches"
    end
  end
end
