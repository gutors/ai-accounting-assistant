require "spec_helper"

ENV["RAILS_ENV"] ||= "test"
require_relative "../../config/environment"

RSpec.describe "Public pilot offer" do
  let(:client) { Rack::MockRequest.new(Rails.application) }
  let(:response) { client.get("/piloto.html") }
  let(:page) { Nokogiri::HTML(response.body) }

  it "offers an assisted close" do
    expect(response.status).to eq(200)
    expect(page.at_css("html")["lang"]).to eq("pt-BR")
    [ ".hero", "#piloto" ].each do |section|
      content = page.at_css(section)
      expect(content.text).to include("três organizações", "R$ 99 por organização ao mês", "gratuito")
      uri = URI(content.at_css("a.primary")["href"])
      expect([ uri.scheme, uri.host, uri.path ]).to eq([ "https", "wa.me", "/5551989750847" ])
      expect(URI.decode_www_form(uri.query).to_h.fetch("text")).to eq("Olá! Eu cuido do fechamento de uma organização e queria conversar sobre o próximo mês.")
    end
    expect(page.at_css("#piloto").text).to include("depende do seu aceite")
  end

  it "shows the sample delivery" do
    expect(page.at_css("a[href='#exemplo']")).to be_present
    expect(page.at_css(".sheet").text).to include("R$ 480,00", "Nota 14377", "R$ 300,00", "Nota 14378", "R$ 180,00", "dados fictícios")
    expect(page.at_css("#exemplo .sample").text).to include("11/05/2026", "R$ 480,00", "14377.xml + 14378.xml")
    { "a[download]" => [ "href", "pacote-demonstracao.zip" ], "video[controls] source" => [ "src", "fechamento-90s.mp4" ] }.each do |selector, (attribute, name)|
      asset = client.get(page.at_css(selector)[attribute])
      expect(asset.status).to eq(200)
      expect(asset.body.b).to eq(File.binread(Rails.root.join("docs/piloto-comercial", name)))
    end
  end

  it "explains qualification" do
    expect(page.css(".steps li").size).to eq(3)
    expect(page.at_css(".steps").text).to include("só vê os próprios envios", "você confirma", "exceção registrada", "Drive da organização", "Você entrega")
    expect(page.at_css("#piloto").text).to include("15 minutos", "coordenador financeiro", "formato do extrato")
    answers = page.css(".faq details").map(&:text)
    expect(answers.size).to eq(4)
    expect(answers[0]).to include("Banco do Brasil", "PagSeguro", "amostra fictícia")
    expect(answers[1]).to include("exceção documental")
    expect(answers[2]).to include("sem criar uma conta")
    expect(answers[3]).to include("somente com o seu aceite")
  end

  it "connects prospecting" do
    guide = Rails.root.join("docs/piloto-comercial/README.md").read
    expect(guide).to include("/piloto.html#exemplo", "cinco conversas", "data marcada", "duas das três organizações pagarem e utilizarem o sistema no segundo fechamento")
  end
end
