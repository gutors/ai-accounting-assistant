require "rails_helper"

RSpec.describe AssistedSuggestionReader, type: :model do
  def stub_env(vars)
    original = vars.keys.to_h { |k| [ k, ENV[k] ] }
    vars.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    original.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  def success_response(content_hash, fenced: false)
    raw = JSON.generate(content_hash)
    raw = "```json\n#{raw}\n```" if fenced
    body = JSON.generate({
      choices: [
        { message: { content: raw } }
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
    captured = nil
    allow(Net::HTTP).to receive(:new).and_return(http)
    if response_or_error.is_a?(Exception)
      allow(http).to receive(:request).and_raise(response_or_error)
    else
      allow(http).to receive(:request) do |req|
        captured = req
        response_or_error
      end
    end
    -> { captured }
  end

  it "returns Unavailable without HTTP call when neither AI_API_KEY nor AI_VISION_API_KEY is set" do
    expect(Net::HTTP).not_to receive(:new)

    stub_env("AI_API_KEY" => "", "AI_VISION_API_KEY" => "") do
      expect(AssistedSuggestionReader::HttpClient.new.suggest({ month: "2026-08" }))
        .to be_a(AssistedSuggestionReader::Unavailable)
    end
  end

  it "reuses AI_VISION_API_KEY and AI_VISION_BASE_URL when AI_API_KEY/AI_BASE_URL are unset and clamps timeout to 60" do
    http = instance_double(Net::HTTP)
    allow(http).to receive(:use_ssl=)
    expect(http).to receive(:open_timeout=).with(60)
    expect(http).to receive(:read_timeout=).with(60)
    captured = nil
    allow(http).to receive(:request) do |req|
      captured = req
      success_response({
        matches: [
          {
            payment_ids: [ 10 ],
            supporting_document_ids: [ 20, 21 ],
            reason: "Reembolso cobre dois cupons da legenda",
            draft_observation: "Sinal pago por fora"
          },
          {
            payment_ids: [ 12, "bad" ],
            supporting_document_ids: [ 22 ],
            reason: "Corrompido"
          }
        ],
        exceptions: [
          {
            payment_id: 11,
            exception_kind: "bank_fee",
            extra_exception_kind_id: nil,
            reason: "Tarifa mensal do pacote"
          }
        ]
      })
    end
    allow(Net::HTTP).to receive(:new).and_return(http)

    stub_env(
      "AI_API_KEY" => nil,
      "AI_VISION_API_KEY" => "sk-vision-fallback",
      "AI_BASE_URL" => nil,
      "AI_VISION_BASE_URL" => "https://fallback.example/v1/",
      "AI_SUGGESTION_MODEL" => "custom-suggest",
      "AI_SUGGESTION_TIMEOUT_SECONDS" => "99"
    ) do
      result = AssistedSuggestionReader::HttpClient.new.suggest({ month: "2026-08" })

      expect(result).to be_a(AssistedSuggestionReader::Result)
      expect(result.matches.size).to eq(2)
      expect(result.matches.first.payment_ids).to eq([ 10 ])
      expect(result.matches.first.supporting_document_ids).to eq([ 20, 21 ])
      expect(result.matches.first.draft_observation).to eq("Sinal pago por fora")
      expect(result.matches.second.payment_ids).to eq([])
      expect(result.exceptions.size).to eq(1)
      expect(result.exceptions.first.exception_kind).to eq("bank_fee")
    end

    expect(captured.path).to eq("/v1/chat/completions")
    expect(captured["Authorization"]).to eq("Bearer sk-vision-fallback")
    expect(JSON.parse(captured.body)["model"]).to eq("custom-suggest")
  end

  it "prefers AI_API_KEY and AI_BASE_URL over AI_VISION_* and clamps timeout to 1..60" do
    http = instance_double(Net::HTTP)
    allow(http).to receive(:use_ssl=)
    expect(http).to receive(:open_timeout=).with(1)
    expect(http).to receive(:read_timeout=).with(1)
    captured = nil
    allow(http).to receive(:request) do |req|
      captured = req
      success_response({ matches: [], exceptions: [] }, fenced: true)
    end
    allow(Net::HTTP).to receive(:new).and_return(http)

    stub_env(
      "AI_API_KEY" => "sk-primary",
      "AI_VISION_API_KEY" => "sk-secondary",
      "AI_BASE_URL" => "https://primary.example/v1",
      "AI_VISION_BASE_URL" => "https://secondary.example/v1",
      "AI_SUGGESTION_TIMEOUT_SECONDS" => "0"
    ) do
      result = AssistedSuggestionReader::HttpClient.new.suggest({ month: "2026-08" })
      expect(result).to be_a(AssistedSuggestionReader::Result)
    end

    expect(captured["Authorization"]).to eq("Bearer sk-primary")
  end

  it "returns Unavailable on invalid URL, HTTP 429/500, timeout, and malformed JSON without leaking secrets or data" do
    logs = []
    allow(Rails.logger).to receive(:info) { |msg| logs << msg }
    payload = { payments: [ { id: 1, history: "Pix Secreto ONG 12345" } ] }

    [ "localhost:1234/v1", "ftp://example.com/v1", "https://" ].each do |bad_url|
      stub_env("AI_API_KEY" => "sk-super-secret", "AI_BASE_URL" => bad_url) do
        expect(AssistedSuggestionReader::HttpClient.new.suggest(payload))
          .to be_a(AssistedSuggestionReader::Unavailable)
      end
    end

    [ error_response(429), error_response(500), Net::ReadTimeout.new("timeout") ].each do |outcome|
      stub_http(outcome)
      stub_env("AI_API_KEY" => "sk-super-secret") do
        expect(AssistedSuggestionReader::HttpClient.new.suggest(payload))
          .to be_a(AssistedSuggestionReader::Unavailable)
      end
    end

    [ "[1,2,3]", '{"choices":"oops"}', '{"choices":[{"message":{"content":"[1,2]"}}]}', "{broken" ].each do |bad_body|
      resp = Net::HTTPOK.new("1.1", "200", "OK")
      allow(resp).to receive(:body).and_return(bad_body)
      stub_http(resp)
      stub_env("AI_API_KEY" => "sk-super-secret") do
        expect(AssistedSuggestionReader::HttpClient.new.suggest(payload))
          .to be_a(AssistedSuggestionReader::Unavailable)
      end
    end

    joined = logs.join("\n")
    expect(joined).not_to include("sk-super-secret")
    expect(joined).not_to include("Pix Secreto ONG 12345")
    expect(logs).to include("assisted_suggestion_reader http_status=429")
    expect(logs).to include("assisted_suggestion_reader http_status=500")
    expect(logs).to include("assisted_suggestion_reader error=Net::ReadTimeout")
  end

  it "sanitizes confidence and pix_proof_document_ids strictly" do
    stub_http(
      success_response({
        matches: [
          { payment_ids: [ 1 ], supporting_document_ids: [ 2 ], reason: "Alta", confidence: "high" },
          { payment_ids: [ 3 ], supporting_document_ids: [ 4 ], reason: "Inválida", confidence: "medium" }
        ],
        exceptions: [
          { payment_id: 5, exception_kind: "bank_fee", extra_exception_kind_id: nil, reason: "Tarifa", confidence: "high" }
        ],
        pix_proof_document_ids: [ 10, 20 ]
      })
    )

    stub_env("AI_API_KEY" => "sk-test") do
      result = AssistedSuggestionReader::HttpClient.new.suggest({ month: "2026-08" })
      expect(result.matches.map(&:confidence)).to eq([ "high", "attention" ])
      expect(result.exceptions.first.confidence).to eq("high")
      expect(result.pix_proof_document_ids).to eq([ 10, 20 ])
    end
  end
end
