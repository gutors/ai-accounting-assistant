require "json"
require "net/http"
require "uri"

module AssistedSuggestionReader
  MatchProposal = Data.define(:payment_ids, :supporting_document_ids, :reason, :draft_observation, :confidence) do
    def initialize(payment_ids:, supporting_document_ids:, reason:, draft_observation:, confidence: "attention")
      super
    end
  end
  ExceptionProposal = Data.define(:payment_id, :exception_kind, :extra_exception_kind_id, :reason, :confidence) do
    def initialize(payment_id:, exception_kind:, extra_exception_kind_id:, reason:, confidence: "attention")
      super
    end
  end
  Result = Data.define(:matches, :exceptions, :pix_proof_document_ids) do
    def initialize(matches:, exceptions:, pix_proof_document_ids: [])
      super
    end
  end
  Unavailable = Data.define

  DEFAULT_BASE_URL = "https://api.openai.com/v1"
  DEFAULT_MODEL = "gpt-4o-mini"
  DEFAULT_TIMEOUT_SECONDS = 20
  MIN_TIMEOUT_SECONDS = 1
  MAX_TIMEOUT_SECONDS = 60

  PROMPT = <<~TEXT.freeze
    Você analisa pagamentos pendentes e documentos de suporte residuais de um fechamento mensal de ONG brasileira.
    Responda SOMENTE com um objeto JSON com as chaves "matches", "exceptions" e "pix_proof_document_ids":
    - "matches": lista de objetos { "payment_ids": [int], "supporting_document_ids": [int], "reason": "motivo curto e objetivo", "draft_observation": "texto opcional ou null", "confidence": "high" | "attention" }.
      Use apenas formas válidas: 1 pagamento para 1..N documentos, ou N pagamentos para 1 documento.
      Use "confidence": "high" apenas quando valor, data e contexto forem claramente coerentes e sem divergência; caso contrário use "attention".
      Nunca repita o mesmo payment_id ou supporting_document_id em duas propostas.
      Considere razão social vs nome fantasia/abreviação, proximidade de data e context_caption.
      Preencha draft_observation apenas quando a soma dos documentos for menor que a soma dos pagamentos (ex.: sinal pago por fora).
    - "exceptions": lista de objetos { "payment_id": int, "exception_kind": "bank_fee" | "accountant_fee" | null, "extra_exception_kind_id": int | null, "reason": "motivo curto e objetivo", "confidence": "high" | "attention" }.
      Use apenas as ofertas presentes em exception_offers. Não sugira exceção para payment_id já usado em matches.
    - "pix_proof_document_ids": lista de IDs inteiros de documentos que pareçam apenas comprovantes bancários de transferência/Pix sem valor fiscal.
    Não invente IDs e não explique fora do JSON.
  TEXT

  class << self
    def current
      @current ||= build
    end

    def current=(client)
      @current = client
    end

    def reset!
      @current = Fake.new
    end

    def build
      HttpClient.new
    end
  end

  class Fake
    attr_reader :calls

    def initialize
      @calls = []
      @response = Result.new(matches: [], exceptions: [])
      @error = nil
    end

    def respond(matches: [], exceptions: [], pix_proof_document_ids: [])
      @error = nil
      @response = Result.new(
        matches: Array(matches),
        exceptions: Array(exceptions),
        pix_proof_document_ids: Array(pix_proof_document_ids)
      )
    end

    def unavailable!
      @error = nil
      @response = Unavailable.new
    end

    def fail_with(error)
      @error = error
    end

    def call_count
      @calls.size
    end

    def suggest(payload)
      @calls << payload
      raise @error if @error

      @response
    end
  end

  class HttpClient
    def suggest(payload)
      api_key = resolved_api_key
      return Unavailable.new unless api_key

      response = post_request(api_key: api_key, payload: payload)
      unless response.is_a?(Net::HTTPSuccess)
        Rails.logger.info("assisted_suggestion_reader http_status=#{response.code}")
        return Unavailable.new
      end

      parse_response(response.body)
    rescue Timeout::Error, Net::OpenTimeout, Net::ReadTimeout, Net::ProtocolError,
      SocketError, SystemCallError, OpenSSL::SSL::SSLError, JSON::ParserError,
      URI::InvalidURIError, ArgumentError, IOError => e
      Rails.logger.info("assisted_suggestion_reader error=#{e.class}")
      Unavailable.new
    end

    private

    def resolved_api_key
      ENV["AI_API_KEY"].to_s.strip.presence || ENV["AI_VISION_API_KEY"].to_s.strip.presence
    end

    def resolved_base_url
      ENV["AI_BASE_URL"].to_s.strip.presence ||
        ENV["AI_VISION_BASE_URL"].to_s.strip.presence ||
        DEFAULT_BASE_URL
    end

    def resolved_model
      ENV["AI_SUGGESTION_MODEL"].to_s.strip.presence ||
        ENV["AI_VISION_MODEL"].to_s.strip.presence ||
        DEFAULT_MODEL
    end

    def resolved_timeout
      raw = ENV["AI_SUGGESTION_TIMEOUT_SECONDS"].presence || ENV["AI_VISION_TIMEOUT_SECONDS"].presence
      parsed = raw.nil? ? DEFAULT_TIMEOUT_SECONDS : Integer(raw, exception: false)
      (parsed || DEFAULT_TIMEOUT_SECONDS).clamp(MIN_TIMEOUT_SECONDS, MAX_TIMEOUT_SECONDS)
    end

    def post_request(api_key:, payload:)
      uri = URI.parse("#{resolved_base_url.chomp('/')}/chat/completions")
      raise URI::InvalidURIError, "base URL must be HTTP(S)" unless uri.is_a?(URI::HTTP) && uri.host.present?

      timeout = resolved_timeout
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = timeout
      http.read_timeout = timeout

      request = Net::HTTP::Post.new(uri.request_uri)
      request["Authorization"] = "Bearer #{api_key}"
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(
        model: resolved_model,
        temperature: 0,
        response_format: { type: "json_object" },
        messages: [
          { role: "system", content: PROMPT },
          { role: "user", content: JSON.generate(payload) }
        ]
      )

      http.request(request)
    end

    def parse_response(body)
      envelope = JSON.parse(body.to_s)
      return Unavailable.new unless envelope.is_a?(Hash)

      choices = envelope["choices"]
      return Unavailable.new unless choices.is_a?(Array) && choices.first.is_a?(Hash)

      raw_content = choices.first.dig("message", "content")
      return Unavailable.new unless raw_content.is_a?(String)

      cleaned = raw_content.strip.gsub(/\A```(?:json)?\s*|\s*```\z/i, "")
      parsed = JSON.parse(cleaned)
      return Unavailable.new unless parsed.is_a?(Hash)

      Result.new(
        matches: parse_matches(parsed["matches"]),
        exceptions: parse_exceptions(parsed["exceptions"]),
        pix_proof_document_ids: strict_int_array(parsed["pix_proof_document_ids"])
      )
    end

    def parse_matches(raw)
      return [] unless raw.is_a?(Array)

      raw.filter_map do |entry|
        next unless entry.is_a?(Hash)

        MatchProposal.new(
          payment_ids: strict_int_array(entry["payment_ids"]),
          supporting_document_ids: strict_int_array(entry["supporting_document_ids"]),
          reason: entry["reason"].is_a?(String) ? entry["reason"] : nil,
          draft_observation: entry["draft_observation"].is_a?(String) ? entry["draft_observation"] : nil,
          confidence: sanitize_confidence(entry["confidence"])
        )
      end
    end

    def parse_exceptions(raw)
      return [] unless raw.is_a?(Array)

      raw.filter_map do |entry|
        next unless entry.is_a?(Hash)

        payment_id = strict_positive_int(entry["payment_id"])
        next unless payment_id

        ExceptionProposal.new(
          payment_id: payment_id,
          exception_kind: entry["exception_kind"].is_a?(String) ? entry["exception_kind"] : nil,
          extra_exception_kind_id: strict_positive_int(entry["extra_exception_kind_id"]),
          reason: entry["reason"].is_a?(String) ? entry["reason"] : nil,
          confidence: sanitize_confidence(entry["confidence"])
        )
      end
    end

    def sanitize_confidence(value)
      %w[high attention].include?(value) ? value : "attention"
    end

    def strict_int_array(value)
      return [] unless value.is_a?(Array)
      return [] unless value.all? { |item| strict_positive_int(item) }

      value.uniq
    end

    def strict_positive_int(value)
      value if value.is_a?(Integer) && value.positive?
    end
  end
end
