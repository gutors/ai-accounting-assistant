require "rails_helper"

RSpec.describe "Context caption in coordinator lote", type: :system do
  include_context "lote system"

  it "shows Legenda do lote and per-item Legenda de contexto for 2+ files and persists effective captions (Criterion 9)" do
    open_lote
    attach_file "file", padaria_farmacia, make_visible: true
    wait_pronto("Farmácia São José")

    expect(page).to have_field("Legenda do lote (opcional)")
    expect(page).to have_field("Legenda de contexto (opcional)")

    fill_in "Legenda do lote (opcional)", with: "Pgto Cesar 3 notas"
    find("[data-lote-id]", text: "proc-nfe-farmacia.xml").click
    fill_in "Legenda de contexto (opcional)", with: "Cupom combustível"

    click_button "Incluir prontos (2)"

    expect(page).to have_css("#sem-mes", text: "Padaria Central")
    expect(page).to have_css("#sem-mes", text: "Farmácia São José")

    padaria = SupportingDocument.find_by!(payee: "Padaria Central")
    farmacia = SupportingDocument.find_by!(payee: "Farmácia São José")
    expect(padaria.context_caption).to eq("Pgto Cesar 3 notas")
    expect(padaria.intake_channel).to eq("web")
    expect(farmacia.context_caption).to eq("Cupom combustível")
    expect(farmacia.intake_channel).to eq("web")
  end

  it "hides Legenda do lote and persists per-item Legenda de contexto when 1 file is queued (Criterion 10)" do
    open_lote
    attach_file "file", padaria_farmacia.first, make_visible: true
    wait_one_xml

    expect(page).to have_no_field("Legenda do lote (opcional)")
    expect(page).to have_field("Legenda de contexto (opcional)")

    fill_in "Legenda de contexto (opcional)", with: "Nota única do mês"
    click_button "Incluir documento"

    expect(page).to have_css("#sem-mes", text: "Padaria Central")
    doc = SupportingDocument.find_by!(payee: "Padaria Central")
    expect(doc.context_caption).to eq("Nota única do mês")
    expect(doc.intake_channel).to eq("web")
  end
end
