require "base64"
require "json"
require "net/http"
require "uri"

module VisionDocumentReader
  Result = Data.define(:kind, :amount_cents, :document_on, :payee, :chave, :pix_proof) do
    def initialize(kind: nil, amount_cents: nil, document_on: nil, payee: nil, chave: nil, pix_proof: false)
      super
    end
  end
  Miss = Data.define

  DEFAULT_BASE_URL = "https://api.openai.com/v1"
  DEFAULT_MODEL = "gpt-4o-mini"
  DEFAULT_TIMEOUT_SECONDS = 15
  MIN_TIMEOUT_SECONDS = 1
  MAX_TIMEOUT_SECONDS = 60
  MAX_PDF_PAGES = 2

  PROMPT = <<~TEXT.freeze
    Analise as imagens deste documento fiscal ou recibo brasileiro e responda SOMENTE com um objeto JSON com as chaves:
    - "kind": "nota_fiscal" ou "recibo" (ou null se não for possível identificar).
    - "amount_cents": valor total pago em centavos como número inteiro positivo (ex.: R$ 125,00 -> 12500). Nunca retorne float ou string. Use null se ilegível.
    - "document_on": data do documento no formato "YYYY-MM-DD" (ou null se ilegível).
    - "payee": para nota fiscal, o nome/razão social do emitente/estabelecimento; para recibo, obrigatoriamente o nome de QUEM RECEBEU o pagamento (favorecido), NUNCA de quem pagou (pagador). Máximo 200 caracteres. Use null se ilegível.
    - "chave": chave de acesso da NF-e/NFC-e com exatamente 44 dígitos numéricos quando legível, ou null.
    - "pix_proof": true se a imagem for comprovante bancário de transferência/Pix sem valor fiscal, senão false.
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
      @results = {}
      @errors = {}
      @calls = []
    end

    def set(filename, kind: nil, amount_cents: nil, document_on: nil, payee: nil, chave: nil, pix_proof: false)
      @results[filename] = Result.new(
        kind: kind,
        amount_cents: amount_cents,
        document_on: document_on,
        payee: payee,
        chave: chave,
        pix_proof: pix_proof
      )
    end

    def miss(filename)
      @results[filename] = Miss.new
    end

    def fail_with(filename, error)
      @errors[filename] = error
    end

    def call_count
      @calls.size
    end

    def read(bytes:, filename:)
      @calls << filename
      raise @errors[filename] if @errors.key?(filename)

      @results.fetch(filename) { Miss.new }
    end
  end

  class HttpClient
    MIME_BY_EXT = {
      ".jpg" => "image/jpeg",
      ".jpeg" => "image/jpeg",
      ".png" => "image/png",
      ".webp" => "image/webp"
    }.freeze

    def read(bytes:, filename:)
      api_key = ENV["AI_VISION_API_KEY"].to_s.strip
      return Miss.new if api_key.empty?

      images = extract_images(bytes, filename)
      return Miss.new if images.empty?

      response = post_request(api_key: api_key, images: images)
      unless response.is_a?(Net::HTTPSuccess)
        Rails.logger.info("vision_document_reader http_status=#{response.code}")
        return Miss.new
      end

      parse_response(response.body)
    rescue Timeout::Error, Net::OpenTimeout, Net::ReadTimeout, Net::ProtocolError,
      SocketError, SystemCallError, OpenSSL::SSL::SSLError, JSON::ParserError,
      URI::InvalidURIError, ArgumentError, IOError => e
      Rails.logger.info("vision_document_reader error=#{e.class}")
      Miss.new
    end

    private

    def extract_images(bytes, filename)
      return [] if bytes.blank?

      ext = File.extname(filename.to_s).downcase
      if ext == ".pdf" || PhotoPdf.pdf?(bytes)
        pages = Array(PhotoPdf.png_pages(bytes, max_pages: MAX_PDF_PAGES)).first(MAX_PDF_PAGES)
        pages.map { |png| { mime: "image/png", bytes: png } }
      else
        mime = MIME_BY_EXT[ext] || sniff_mime(bytes)
        return [] unless mime

        [ { mime: mime, bytes: bytes } ]
      end
    end

    def sniff_mime(bytes)
      if bytes.byteslice(0, 8) == "\x89PNG\r\n\x1A\n".b
        "image/png"
      elsif bytes.byteslice(0, 2) == "\xFF\xD8".b
        "image/jpeg"
      elsif bytes.byteslice(0, 4) == "RIFF".b && bytes.byteslice(8, 4) == "WEBP".b
        "image/webp"
      end
    end

    def post_request(api_key:, images:)
      base_url = ENV["AI_VISION_BASE_URL"].to_s.strip.presence || DEFAULT_BASE_URL
      uri = URI.parse("#{base_url.chomp('/')}/chat/completions")
      raise URI::InvalidURIError, "base URL must be HTTP(S)" unless uri.is_a?(URI::HTTP) && uri.host.present?
      model = ENV["AI_VISION_MODEL"].to_s.strip.presence || DEFAULT_MODEL
      timeout = resolved_timeout

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = timeout
      http.read_timeout = timeout

      request = Net::HTTP::Post.new(uri.request_uri)
      request["Authorization"] = "Bearer #{api_key}"
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(build_payload(model: model, images: images))

      http.request(request)
    end

    def build_payload(model:, images:)
      content = [ { type: "text", text: "Extraia os campos deste documento." } ]
      images.each do |image|
        encoded = Base64.strict_encode64(image[:bytes])
        content << {
          type: "image_url",
          image_url: { url: "data:#{image[:mime]};base64,#{encoded}" }
        }
      end

      {
        model: model,
        temperature: 0,
        response_format: { type: "json_object" },
        messages: [
          { role: "system", content: PROMPT },
          { role: "user", content: content }
        ]
      }
    end

    def resolved_timeout
      raw = ENV["AI_VISION_TIMEOUT_SECONDS"]
      parsed = raw.nil? ? DEFAULT_TIMEOUT_SECONDS : Integer(raw, exception: false)
      (parsed || DEFAULT_TIMEOUT_SECONDS).clamp(MIN_TIMEOUT_SECONDS, MAX_TIMEOUT_SECONDS)
    end

    def parse_response(body)
      envelope = JSON.parse(body.to_s)
      return Miss.new unless envelope.is_a?(Hash)

      choices = envelope["choices"]
      return Miss.new unless choices.is_a?(Array) && choices.first.is_a?(Hash)

      raw_content = choices.first.dig("message", "content")
      return Miss.new unless raw_content.is_a?(String)

      cleaned = raw_content.strip.gsub(/\A```(?:json)?\s*|\s*```\z/i, "")
      payload = JSON.parse(cleaned)
      return Miss.new unless payload.is_a?(Hash)

      sanitize_result(payload)
    end

    def sanitize_result(payload)
      kind = sanitize_kind(payload["kind"])
      amount_cents = sanitize_amount_cents(payload["amount_cents"])
      document_on = sanitize_date(payload["document_on"])
      payee = sanitize_payee(payload["payee"])
      chave = sanitize_chave(payload["chave"])

      pix_proof = payload["pix_proof"] == true

      if kind.nil? && amount_cents.nil? && document_on.nil? && payee.nil? && chave.nil? && !pix_proof
        return Miss.new
      end

      Result.new(
        kind: kind,
        amount_cents: amount_cents,
        document_on: document_on,
        payee: payee,
        chave: chave,
        pix_proof: pix_proof
      )
    end

    def sanitize_kind(value)
      %w[nota_fiscal recibo].include?(value) ? value : nil
    end

    def sanitize_amount_cents(value)
      value if value.is_a?(Integer) && value.positive?
    end

    def sanitize_date(value)
      return unless value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

      Date.iso8601(value)
    rescue Date::Error, ArgumentError
      nil
    end

    def sanitize_payee(value)
      return unless value.is_a?(String)

      cleaned = value.squish
      cleaned.slice(0, SupportingDocument::PAYEE_MAX) if cleaned.present?
    end

    def sanitize_chave(value)
      return unless value.is_a?(String)

      digits = value.gsub(/\D/, "")
      digits if digits.length == 44
    end
  end
end
