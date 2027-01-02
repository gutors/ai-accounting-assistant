require "rails_helper"

RSpec.describe "Document lote vision preview and kind switch", type: :system do
  include_context "lote system"

  it "marks full vision reads Pronto, partial reads Digitar, toggles chave with Tipo, and saves switched kind (criteria 8-10)" do
    stub_vision_fields(
      "cheio.jpg",
      kind: "recibo",
      amount_cents: 12000,
      document_on: Date.new(2026, 8, 11),
      payee: "Maria Souza"
    )
    stub_vision_fields(
      "parcial.jpg",
      kind: "recibo",
      amount_cents: 7500,
      document_on: Date.new(2026, 8, 12),
      payee: nil
    )

    open_lote
    attach_file "file", [
      write_upload("cheio.jpg", "jpeg-full"),
      write_upload("parcial.jpg", "jpeg-partial")
    ], make_visible: true

    expect(find("[data-lote-id]", text: "cheio.jpg")).to have_css("[data-lote-status]", text: "Pronto")
    expect(find("[data-lote-id]", text: "parcial.jpg")).to have_css("[data-lote-status]", text: "Digitar")

    find("[data-lote-id]", text: "parcial.jpg").click
    expect(page).to have_css("[data-origin=amount]", text: "Lido da foto")
    expect(page).to have_css("[data-origin=date]", text: "Lido da foto")
    expect(page).to have_css("[data-origin=payee]", text: "Digitado")

    find("[data-lote-id]", text: "cheio.jpg").click
    %w[amount date payee].each do |field|
      expect(page).to have_css("[data-origin=#{field}]", text: "Lido da foto")
    end
    expect(page).not_to have_css("#chave", visible: true)

    within("[data-document-lote-target=book]") do
      select "Nota fiscal", from: "kind"
      expect(page).to have_css("#chave", visible: true)
      expect(find("#chave").disabled?).to eq(false)
      find("#chave").set(nfce_chave)

      select "Recibo", from: "kind"
      expect(page).not_to have_css("#chave", visible: true)
      expect(page.find("#chave", visible: :hidden).value).to eq("")

      select "Nota fiscal", from: "kind"
      find("#chave").set(nfce_chave)
    end
    click_button "Incluir prontos (1)"

    expect(page).to have_css("#sem-mes", text: "Maria Souza")
    saved = SupportingDocument.find_by!(payee: "Maria Souza")
    expect(saved.kind).to eq("nota_fiscal")
    expect(saved.chave).to eq(nfce_chave)
  end
end
