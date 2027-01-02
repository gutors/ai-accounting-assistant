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

  it "promotes batch_caption to the remaining item on 2->1 shrink and clears stale batch_caption" do
    open_lote
    attach_file "file", padaria_farmacia, make_visible: true
    wait_pronto("Farmácia São José")

    fill_in "Legenda do lote (opcional)", with: "Pgto Cesar 2 notas"
    find("[data-lote-id]", text: "proc-nfe-padaria.xml").click
    click_button "Incluir este"

    expect(page).to have_css("#sem-mes", text: "Padaria Central")
    expect(page).to have_no_field("Legenda do lote (opcional)")
    expect(page).to have_field("Legenda de contexto (opcional)", with: "Pgto Cesar 2 notas")

    padaria = SupportingDocument.find_by!(payee: "Padaria Central")
    expect(padaria.context_caption).to eq("Pgto Cesar 2 notas")

    extra_xml = xml_path(
      "proc-nfe-mercado.xml",
      vnf: "42.00",
      emit: "Mercado Bom Preço",
      dhemi: "2026-05-12T10:00:00-03:00",
      chave: lote_chave(2)
    )
    attach_file "file", extra_xml, make_visible: true
    wait_pronto("Mercado Bom Preço")

    expect(page).to have_field("Legenda do lote (opcional)", with: "")
    find("[data-lote-id]", text: "proc-nfe-farmacia.xml").click
    expect(page).to have_field("Legenda de contexto (opcional)", with: "Pgto Cesar 2 notas")

    click_button "Incluir prontos (2)"

    expect(page).to have_css("#sem-mes", text: "Farmácia São José")
    expect(page).to have_css("#sem-mes", text: "Mercado Bom Preço")

    farmacia = SupportingDocument.find_by!(payee: "Farmácia São José")
    mercado = SupportingDocument.find_by!(payee: "Mercado Bom Preço")
    expect(farmacia.context_caption).to eq("Pgto Cesar 2 notas")
    expect(mercado.context_caption).to be_nil
  end
end
