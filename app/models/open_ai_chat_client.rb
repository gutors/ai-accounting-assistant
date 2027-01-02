require "json"
require "net/http"
require "uri"

module OpenAiChatClient
  MIN_TIMEOUT_SECONDS = 1
  MAX_TIMEOUT_SECONDS = 60

  def self.post_json(
    api_key:,
    base_url:,
    model:,
    timeout_seconds:,
    default_timeout:,
    messages:,
    log_prefix:
  )
    return if api_key.blank?

    uri = URI.parse("#{base_url.chomp('/')}/chat/completions")
    raise URI::InvalidURIError, "base URL must be HTTP(S)" unless uri.is_a?(URI::HTTP) && uri.host.present?

    timeout = clamp_timeout(timeout_seconds, default: default_timeout)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = timeout
    http.read_timeout = timeout

    request = Net::HTTP::Post.new(uri.request_uri)
    request["Authorization"] = "Bearer #{api_key}"
    request["Content-Type"] = "application/json"
    request.body = JSON.generate(
      model: model,
      temperature: 0,
      response_format: { type: "json_object" },
      messages: messages
    )

    response = http.request(request)
    unless response.is_a?(Net::HTTPSuccess)
      Rails.logger.info("#{log_prefix} http_status=#{response.code}")
      return
    end

    parse_json_content(response.body)
  rescue Timeout::Error, Net::OpenTimeout, Net::ReadTimeout, Net::ProtocolError,
    SocketError, SystemCallError, OpenSSL::SSL::SSLError, JSON::ParserError,
    URI::InvalidURIError, ArgumentError, IOError => e
    Rails.logger.info("#{log_prefix} error=#{e.class}")
    nil
  end

  def self.clamp_timeout(raw, default:)
    parsed = raw.nil? ? default : Integer(raw, exception: false)
    (parsed || default).clamp(MIN_TIMEOUT_SECONDS, MAX_TIMEOUT_SECONDS)
  end

  def self.parse_json_content(body)
    envelope = JSON.parse(body.to_s)
    return unless envelope.is_a?(Hash)

    choices = envelope["choices"]
    return unless choices.is_a?(Array) && choices.first.is_a?(Hash)

    raw_content = choices.first.dig("message", "content")
    return unless raw_content.is_a?(String)

    cleaned = raw_content.strip.gsub(/\A```(?:json)?\s*|\s*```\z/i, "")
    parsed = JSON.parse(cleaned)
    parsed if parsed.is_a?(Hash)
  end
end
