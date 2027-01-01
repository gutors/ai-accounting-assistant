require "rails_helper"

RSpec.describe MonthPackage, type: :model do
  def organization
    @organization ||= create_organization!(name: "ONG Norte")
  end

  def account
    @account ||= Account.create!(email: "coord@example.com", google_uid: "uid-package")
  end

  def month_and_statement
    @month_and_statement ||= plant_month(organization)
  end

  def month
    month_and_statement[0]
  end

  def statement
    month_and_statement[1]
  end

  def package_files
    MonthPackage.files(month)
  end

  it "package files include resumo-2026-05.xlsx" do
    expect(package_files.keys).to include("resumo-2026-05.xlsx")
  end

  it "statement files are extratos/extrato-conta-principal.pdf and xlsx" do
    attach_statement_files(statement, spreadsheet: "extrato.xlsx")

    expect(package_files.keys).to include(
      "extratos/extrato-conta-principal.pdf",
      "extratos/extrato-conta-principal.xlsx"
    )
  end

  it "csv statement file is extratos/extrato-conta-principal.csv" do
    attach_statement_files(statement, spreadsheet: "extrato.csv")

    expect(package_files.keys).to include("extratos/extrato-conta-principal.csv")
    expect(package_files.keys).not_to include("extratos/extrato-conta-principal.xlsx")
  end

  it "recibo photo path is notas/recibo-2026-05-11-padaria-central-id.jpg" do
    payment = plant_payment(statement, 22000)
    document = plant_recibo(organization, account, payee: "Padaria Central", amount: "220,00")
    Match.confirm(month: month, payments: [ payment ], supporting_documents: [ document ])

    expect(package_files.keys).to include("notas/recibo-2026-05-11-padaria-central-#{document.id}.jpg")
  end

  it "nota photo and xml share notas/nota-2026-05-11-mercado-silva-id stem" do
    payment = plant_payment(statement, 22000)
    document = plant_nota(organization, account, payee: "Mercado Silva", amount: "220,00")
    Match.confirm(month: month, payments: [ payment ], supporting_documents: [ document ])
    stem = "notas/nota-2026-05-11-mercado-silva-#{document.id}"

    expect(package_files.keys).to include("#{stem}.jpg", "#{stem}.xml")
  end

  it "package files have no notas-sem-casamento prefix" do
    expect(package_files.keys.grep(/\Anotas-sem-casamento\//)).to eq([])
  end

  it "unmatched-in-package recibo path is notas-sem-casamento" do
    document = plant_recibo(organization, account, payee: "Padaria Central", amount: "155,00")
    document.update!(month_id: month.id)

    expect(package_files.keys).to include("notas-sem-casamento/recibo-2026-05-11-padaria-central-#{document.id}.jpg")
    expect(package_files.keys.grep(%r{\Anotas/.*#{document.id}})).to eq([])
  end

  it "matched Mercado stays under notas when Padaria is unmatched-in-package" do
    payment = plant_payment(statement, 22000)
    mercado = plant_recibo(organization, account, payee: "Mercado Silva", amount: "220,00")
    Match.confirm(month: month, payments: [ payment ], supporting_documents: [ mercado ])
    padaria = plant_recibo(organization, account, payee: "Padaria Central", amount: "155,00")
    padaria.update!(month_id: month.id)

    expect(package_files.keys).to include("notas/recibo-2026-05-11-mercado-silva-#{mercado.id}.jpg")
    expect(package_files.keys).to include("notas-sem-casamento/recibo-2026-05-11-padaria-central-#{padaria.id}.jpg")
  end

  it "includes linked and unlinked auxiliary PDFs under extratos/ with exact bytes" do
    bb = BankAccount.create_for(organization: organization, name: "Banco do Brasil", compe: "001")
    linked = AuxiliaryStatement.attach(
      month: month,
      label: "Rende Fácil",
      bank_account: bb,
      pdf: upload_path("rende-facil.pdf", "rende-facil-bytes", "application/pdf")
    )
    unlinked = AuxiliaryStatement.attach(
      month: month,
      label: "Rendimento Poupança",
      bank_account: nil,
      pdf: upload_path("poupanca.pdf", "poupanca-bytes", "application/pdf")
    )

    files = package_files
    expect(linked).to be_persisted
    expect(unlinked).to be_persisted
    expect(files["extratos/extrato-banco-do-brasil-rende-facil.pdf"]).to eq("rende-facil-bytes")
    expect(files["extratos/extrato-rendimento-poupanca.pdf"]).to eq("poupanca-bytes")
  end

  it "deduplicates bank account slug prefix on auxiliary statement package path" do
    bb = BankAccount.create_for(organization: organization, name: "Banco do Brasil", compe: "001")
    AuxiliaryStatement.attach(
      month: month,
      label: "Banco do Brasil Rende Fácil",
      bank_account: bb,
      pdf: upload_path("bb-rende.pdf", "bb-rende-bytes", "application/pdf")
    )

    files = package_files
    expect(files["extratos/extrato-banco-do-brasil-rende-facil.pdf"]).to eq("bb-rende-bytes")
    expect(files.keys).not_to include("extratos/extrato-banco-do-brasil-banco-do-brasil-rende-facil.pdf")
  end

  it "disambiguates unlinked auxiliary colliding with a main BankStatement slug without overwriting" do
    attach_statement_files(statement, spreadsheet: "extrato.xlsx")
    colliding = AuxiliaryStatement.attach(
      month: month,
      label: "Conta Principal",
      bank_account: nil,
      pdf: upload_path("aux-colliding.pdf", "aux-bytes", "application/pdf")
    )

    files = package_files
    expect(files["extratos/extrato-conta-principal.pdf"]).to eq("pdf-bytes")
    expect(files["extratos/extrato-conta-principal-aux-#{colliding.id}.pdf"]).to eq("aux-bytes")
  end
end
