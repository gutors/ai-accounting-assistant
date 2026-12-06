require "spec_helper"
require "zip"
require "digest"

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
    archive = client.get(page.at_css("a[download]")["href"])
    expect(archive.status).to eq(200)
    Zip::File.open_buffer(StringIO.new(archive.body.b)) do |package|
      expect(package.read("2026-05/extratos/extrato-conta-principal.csv")).to include("11/05/2026", "480,00")
      Zip::File.open_buffer(StringIO.new(package.read("2026-05/resumo-2026-05.xlsx"))) do |workbook|
        sheet = Nokogiri::XML(workbook.read("xl/worksheets/sheet1.xml")).remove_namespaces!
        row = sheet.at_xpath("//row[@r='10']")
        expect(row.at_xpath("c[@r='B10']/v").text).to eq("480")
        files = row.at_xpath("c[@r='G10']/v").text.split("; ")
        amounts = files.map do |file|
          Nokogiri::XML(package.read("2026-05/#{file}")).remove_namespaces!.at_xpath("//vNF").text
        end
        expect(amounts).to contain_exactly("300.00", "180.00")
      end
    end
    video = client.get(page.at_css("video[controls] source")["src"])
    expect(video.status).to eq(200)
    # Approved clip: its MP4 movie header records 90,000 ticks at 1,000 ticks per second.
    expect(Digest::SHA256.hexdigest(video.body)).to eq("29299bbbe3abcc6021724eb8a58b02ed4706d9a6345542b450ee6b636c7bfe66")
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
    expect(guide).to include("Acompanhamento dos três pilotos", "Vaga 1", "Vaga 2", "Vaga 3")
    expect(guide).to include("/piloto.html#exemplo", "cinco conversas", "data marcada", "duas das três organizações pagarem e utilizarem o sistema no segundo fechamento")
  end
end
