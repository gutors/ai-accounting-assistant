require "rails_helper"

RSpec.describe VisionDocumentReader, type: :model do
  let(:chave_44) { "43260511222333000181550010000000011123456781" }
  let(:png_bytes) { "\x89PNG\r\n\x1A\nfake-png".b }
  let(:jpeg_bytes) { "\xFF\xD8\xFFfake-jpg".b }
  let(:webp_bytes) { "RIFF\x10\x00\x00\x00WEBPfake".b }

  def stub_env(vars)
    original = vars.keys.to_h { |k| [ k, ENV[k] ] }
    vars.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    original.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  def success_response(content_hash)
    body = JSON.generate({
      choices: [
        { message: { content: JSON.generate(content_hash) } }
      ]
    })
    response = Net::HTTPOK.new("1.1", "200", "OK")
    allow(response).to receive(:body).and_return(body)
    response
  end

  def error_response(code)
    response = Net::HTTPInternalServerError.new("1.1", code.to_s, "Error")
    allow(response).to receive(:body).and_return("boom")
    response
  end

  def stub_http(response_or_error)
    http = instance_double(Net::HTTP)
    allow(http).to receive(:use_ssl=)
    allow(http).to receive(:open_timeout=)
    allow(http).to receive(:read_timeout=)
    captured_request = nil
    allow(Net::HTTP).to receive(:new).and_return(http)
    if response_or_error.is_a?(Exception)
      allow(http).to receive(:request).and_raise(response_or_error)
    else
      allow(http).to receive(:request) do |req|
        captured_request = req
        response_or_error
      end
    end
    -> { captured_request }
  end

  describe "HttpClient configuration and fault handling" do
    it "returns Miss without making an HTTP call when AI_VISION_API_KEY is blank" do
      expect(Net::HTTP).not_to receive(:new)

      stub_env("AI_VISION_API_KEY" => "") do
        result = VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "recibo.jpg")
        expect(result).to be_a(VisionDocumentReader::Miss)
      end
    end

    it "sends OpenAI-compatible payload with receipt payee prompt and parses valid JSON" do
      payload_response = success_response(
        kind: "recibo",
        amount_cents: 12500,
        document_on: "2026-08-14",
        payee: "Maria Souza",
        chave: nil
      )
      get_req = stub_http(payload_response)

      stub_env(
        "AI_VISION_API_KEY" => "sk-test-secret",
        "AI_VISION_BASE_URL" => "https://example.test/v1/",
        "AI_VISION_MODEL" => "custom-vision-model",
        "AI_VISION_TIMEOUT_SECONDS" => "99"
      ) do
        result = VisionDocumentReader::HttpClient.new.read(bytes: webp_bytes, filename: "recibo.webp")

        expect(result).to be_a(VisionDocumentReader::Result)
        expect(result.kind).to eq("recibo")
        expect(result.amount_cents).to eq(12500)
        expect(result.amount_cents).to be_a(Integer)
        expect(result.document_on).to eq(Date.new(2026, 8, 14))
        expect(result.payee).to eq("Maria Souza")
        expect(result.chave).to be_nil
      end

      request = get_req.call
      expect(request.path).to eq("/v1/chat/completions")
      expect(request["Authorization"]).to eq("Bearer sk-test-secret")
      body = JSON.parse(request.body)
      expect(body["model"]).to eq("custom-vision-model")
      expect(body["response_format"]).to eq({ "type" => "json_object" })
      system_prompt = body.dig("messages", 0, "content")
      expect(system_prompt).to include("QUEM RECEBEU")
      expect(system_prompt).to include("quem pagou")
      image_url = body.dig("messages", 1, "content", 1, "image_url", "url")
      expect(image_url).to start_with("data:image/webp;base64,")
    end

    it "caps PDF page conversion to the first 2 pages" do
      allow(PhotoPdf).to receive(:png_pages).and_return([ png_bytes, png_bytes, png_bytes, png_bytes ])
      get_req = stub_http(success_response(kind: "nota_fiscal", amount_cents: 5000, document_on: "2026-08-01", payee: "Loja"))

      stub_env("AI_VISION_API_KEY" => "sk-test-secret") do
        VisionDocumentReader::HttpClient.new.read(bytes: "%PDF-1.4 fake", filename: "multi.pdf")
      end

      content = JSON.parse(get_req.call.body).dig("messages", 1, "content")
      images = content.select { |part| part["type"] == "image_url" }
      expect(images.size).to eq(2)
      expect(PhotoPdf).to have_received(:png_pages).with("%PDF-1.4 fake", max_pages: 2)
    end

    it "clamps timeout between 1 and 60 seconds" do
      http = instance_double(Net::HTTP)
      allow(http).to receive(:use_ssl=)
      expect(http).to receive(:open_timeout=).with(60)
      expect(http).to receive(:read_timeout=).with(60)
      allow(http).to receive(:request).and_return(success_response(kind: "recibo", amount_cents: 100))
      allow(Net::HTTP).to receive(:new).and_return(http)

      stub_env("AI_VISION_API_KEY" => "sk-test-secret", "AI_VISION_TIMEOUT_SECONDS" => "120") do
        VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "r.jpg")
      end

      low_http = instance_double(Net::HTTP)
      allow(low_http).to receive(:use_ssl=)
      expect(low_http).to receive(:open_timeout=).with(1)
      expect(low_http).to receive(:read_timeout=).with(1)
      allow(low_http).to receive(:request).and_return(success_response(kind: "recibo", amount_cents: 100))
      allow(Net::HTTP).to receive(:new).and_return(low_http)

      stub_env("AI_VISION_API_KEY" => "sk-test-secret", "AI_VISION_TIMEOUT_SECONDS" => "0") do
        VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "r.jpg")
      end
    end

    it "accepts valid 44-digit chave stripping non-digits, rejects string amount_cents, and strips fenced json" do
      fenced_body = JSON.generate({
        choices: [
          {
            message: {
              content: "```json\n#{JSON.generate(
                kind: "nota_fiscal",
                amount_cents: "12500",
                document_on: "2026-08-14",
                payee: "Mercado",
                chave: chave_44.scan(/.{4}/).join(" ")
              )}\n```"
            }
          }
        ]
      })
      fenced = Net::HTTPOK.new("1.1", "200", "OK")
      allow(fenced).to receive(:body).and_return(fenced_body)
      stub_http(fenced)

      stub_env("AI_VISION_API_KEY" => "sk-test-secret") do
        result = VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "nf.jpg")
        expect(result).to be_a(VisionDocumentReader::Result)
        expect(result.chave).to eq(chave_44)
        expect(result.amount_cents).to be_nil
      end
    end

    it "sanitizes invalid types strictly and returns Miss when everything is invalid" do
      bad_payload = success_response(
        kind: "outro",
        amount_cents: 125.5,
        document_on: "14/99/2026",
        payee: "A" * 250,
        chave: "123" * 14 + "4" # 43 digits
      )
      stub_http(bad_payload)

      stub_env("AI_VISION_API_KEY" => "sk-test-secret") do
        result = VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "r.jpg")
        expect(result).to be_a(VisionDocumentReader::Result)
        expect(result.kind).to be_nil
        expect(result.amount_cents).to be_nil
        expect(result.document_on).to be_nil
        expect(result.chave).to be_nil
        expect(result.payee.length).to eq(SupportingDocument::PAYEE_MAX)
      end

      zero_and_invalid = success_response(
        kind: "invalido",
        amount_cents: 0,
        document_on: "2026-02-30",
        payee: "   ",
        chave: "1234"
      )
      stub_http(zero_and_invalid)
      stub_env("AI_VISION_API_KEY" => "sk-test-secret") do
        expect(VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "r.jpg"))
          .to be_a(VisionDocumentReader::Miss)
      end

      negative = success_response(amount_cents: -50)
      stub_http(negative)
      stub_env("AI_VISION_API_KEY" => "sk-test-secret") do
        expect(VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "r.jpg"))
          .to be_a(VisionDocumentReader::Miss)
      end
    end

    it "returns Miss on HTTP 500, HTTP 429, timeout, and malformed JSON without logging secrets or bytes" do
      logs = []
      allow(Rails.logger).to receive(:info) { |msg| logs << msg }

      [ error_response(500), error_response(429), Net::ReadTimeout.new("timed out") ].each do |outcome|
        stub_http(outcome)
        stub_env("AI_VISION_API_KEY" => "sk-super-secret") do
          result = VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "r.jpg")
          expect(result).to be_a(VisionDocumentReader::Miss)
        end
      end

      malformed = Net::HTTPOK.new("1.1", "200", "OK")
      allow(malformed).to receive(:body).and_return("{not json")
      stub_http(malformed)
      stub_env("AI_VISION_API_KEY" => "sk-super-secret") do
        expect(VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "r.jpg"))
          .to be_a(VisionDocumentReader::Miss)
      end

      expect(logs.join("\n")).not_to include("sk-super-secret")
      expect(logs.join("\n")).not_to include("fake-jpg")
      expect(logs).to include("vision_document_reader http_status=500")
      expect(logs).to include("vision_document_reader http_status=429")
      expect(logs).to include("vision_document_reader error=Net::ReadTimeout")
      expect(logs).to include("vision_document_reader error=JSON::ParserError")
    end

    it "returns Miss without raising on non-Hash JSON envelopes, malformed choices, and schemeless base URL" do
      [ "[1,2,3]", '{"choices":"oops"}', '{"choices":[123]}' ].each do |bad_body|
        resp = Net::HTTPOK.new("1.1", "200", "OK")
        allow(resp).to receive(:body).and_return(bad_body)
        stub_http(resp)

        stub_env("AI_VISION_API_KEY" => "sk-test-secret") do
          expect(VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "r.jpg"))
            .to be_a(VisionDocumentReader::Miss)
        end
      end

      stub_env("AI_VISION_API_KEY" => "sk-test-secret", "AI_VISION_BASE_URL" => "localhost:1234/v1") do
        expect(VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "r.jpg"))
          .to be_a(VisionDocumentReader::Miss)
      end
    end

    it "parses pix_proof true even when other fields are nil and defaults non-booleans to false" do
      stub_http(success_response(pix_proof: true))
      stub_env("AI_VISION_API_KEY" => "sk-test-secret") do
        result = VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "pix.jpg")
        expect(result).to be_a(VisionDocumentReader::Result)
        expect(result.pix_proof).to be(true)
      end

      stub_http(success_response(kind: "recibo", amount_cents: 500, pix_proof: "true"))
      stub_env("AI_VISION_API_KEY" => "sk-test-secret") do
        result = VisionDocumentReader::HttpClient.new.read(bytes: jpeg_bytes, filename: "rec.jpg")
        expect(result.pix_proof).to be(false)
      end
    end
  end
end
