require "rails_helper"
require "capybara/cuprite"

RSpec.describe "Context caption display and responsive layout", type: :system do
  before do
    driven_by :cuprite, screen_size: [ 1280, 900 ], options: {
      browser_options: { "no-sandbox": nil },
      process_timeout: 30,
      timeout: 20
    }
  end

  def sign_in_through_google(account)
    stub_google_oauth(email: account.email, uid: account.google_uid)
    visit "/auth/google_oauth2/callback"
    expect(page).to have_css("header nav")
  end

  def plant_doc(organization, account, **overrides)
    SupportingDocument.insert(
      **{
        organization: organization,
        account: account,
        kind: "recibo",
        amount: "155,00",
        date: "2026-05-11",
        payee: "Padaria Central",
        photo: photo_jpg
      }.merge(overrides)
    )
  end

  def expect_no_horizontal_overflow
    overflow = page.evaluate_script("document.documentElement.scrollWidth > window.innerWidth")
    expect(overflow).to eq(false)
  end

  def expect_unique_dom_ids
    dupes = page.evaluate_script(<<~JS)
      (function() {
        const seen = new Set();
        const out = [];
        document.querySelectorAll("[id]").forEach((el) => {
          if (seen.has(el.id)) out.push(el.id);
          seen.add(el.id);
        });
        return out;
      })()
    JS
    expect(dupes).to eq([])
  end

  it "shows Legenda in match picker, Documentos selecionados (including suggestion), and Ver detalhes (Criterion 13)" do
    account, organization = plant_coordinator
    month, statement = plant_month(organization)
    month.update!(accounts_confirmed: true)
    plant_payment(statement, 15500, history: "PIX PADARIA CENTRAL", occurred_on: Date.new(2026, 5, 11))
    suggested_doc = plant_doc(
      organization,
      account,
      payee: "Padaria Central",
      amount: "155,00",
      date: "2026-05-11",
      context_caption: "Pgto Cesar 3 notas"
    )
    extra_doc = plant_doc(
      organization,
      account,
      payee: "Papelaria Sul",
      amount: "45,00",
      date: "2026-05-12",
      context_caption: "Notas leo cartório"
    )
    sign_in_through_google(account)

    visit "/months/#{month.year_month}/matches"

    expect(page).to have_css("[data-month-match-target='selectedDocuments']", text: "Legenda: Pgto Cesar 3 notas")

    click_button "Adicionar documento"
    expect(page).to have_css("[data-row='pool-document'][data-document-id='#{suggested_doc.id}']", text: "Legenda: Pgto Cesar 3 notas")
    expect(page).to have_css("[data-row='pool-document'][data-document-id='#{extra_doc.id}']", text: "Legenda: Notas leo cartório")

    find("[data-row='pool-document'][data-document-id='#{extra_doc.id}']").find("input[type='checkbox']").check
    expect(page).to have_css("[data-month-match-target='selectedDocuments']", text: "Legenda: Notas leo cartório")

    click_button "Confirmar casamento"

    expect(page).to have_css("tr[data-match-id]")
    find("summary", text: "Ver detalhes").click
    expect(page).to have_css(".match-details", text: "Legenda: Pgto Cesar 3 notas")
    expect(page).to have_css(".match-details", text: "Legenda: Notas leo cartório")
  end

  it "renders long unbroken context_caption with zero horizontal overflow at 1280x900 and 390x844 across all screens (Criterion 14)" do
    coord, organization = plant_coordinator
    submitter, _ = plant_submitter(organization: organization)
    month, statement = plant_month(organization)
    month.update!(accounts_confirmed: true)
    long_caption = "LegendaSemEspaco_" + ("X" * 483)

    web_doc = plant_doc(
      organization,
      submitter,
      payee: "Padaria Central",
      amount: "155,00",
      date: "2026-05-11",
      context_caption: long_caption,
      observation: "Observação formal separada"
    )
    whatsapp_doc = plant_doc(
      organization,
      coord,
      payee: "Cartório Central",
      amount: "200,00",
      date: "2026-05-12",
      context_caption: long_caption,
      intake_channel: SupportingDocument::CHANNEL_WHATSAPP
    )
    plant_payment(statement, 15500, history: "PIX PADARIA CENTRAL", occurred_on: Date.new(2026, 5, 11))
    confirmed_payment = plant_payment(statement, 20000, history: "PIX CARTORIO", occurred_on: Date.new(2026, 5, 12))
    Match.confirm(month: month, payments: [ confirmed_payment ], supporting_documents: [ whatsapp_doc ])

    sign_in_through_google(coord)
    [
      "/supporting_documents",
      "/supporting_documents/#{web_doc.id}/edit",
      "/supporting_documents/#{whatsapp_doc.id}/edit",
      "/months/#{month.year_month}",
      "/months/#{month.year_month}/matches"
    ].each do |path|
      page.current_window.resize_to(1280, 900)
      visit path
      if path.end_with?("/matches")
        click_button "Adicionar documento"
        find("summary", text: "Ver detalhes").click
      end
      expect_unique_dom_ids
      expect_no_horizontal_overflow

      page.current_window.resize_to(390, 844)
      expect_no_horizontal_overflow
    end

    sign_in_through_google(submitter)
    page.current_window.resize_to(1280, 900)
    visit "/supporting_documents"
    expect(page).to have_css("#sem-mes [data-document-caption]", text: "Legenda: #{long_caption}")
    expect_unique_dom_ids
    expect_no_horizontal_overflow

    page.current_window.resize_to(390, 844)
    expect_no_horizontal_overflow
  end

  it "renders open coordinator batch and submitter single upload forms with zero overflow at 1280x900 and 390x844 (Criterion 14)" do
    coord, organization = plant_coordinator
    submitter, _ = plant_submitter(organization: organization)
    long_caption = "LegendaAberta_" + ("Y" * 486)

    xml_one = Rails.root.join("tmp", "overflow-nfe-1.xml")
    xml_two = Rails.root.join("tmp", "overflow-nfe-2.xml")
    FileUtils.mkdir_p(xml_one.dirname)
    File.binwrite(
      xml_one,
      authorized_nfe_xml(
        vnf: "155.00",
        emit: "Padaria Central",
        dhemi: "2026-05-11T10:00:00-03:00",
        chave: "43260511222333000181550010000000011123456791"
      )
    )
    File.binwrite(
      xml_two,
      authorized_nfe_xml(
        vnf: "89.40",
        emit: "Farmácia São José",
        dhemi: "2026-05-12T10:00:00-03:00",
        chave: "43260511222333000181550010000000011123456792"
      )
    )

    sign_in_through_google(coord)
    page.current_window.resize_to(1280, 900)
    visit "/supporting_documents"
    attach_file "file", [ xml_one, xml_two ], make_visible: true
    expect(page).to have_css("[data-lote-status]", text: "Pronto", count: 2)
    fill_in "Legenda do lote (opcional)", with: long_caption
    fill_in "Legenda de contexto (opcional)", with: long_caption
    expect_unique_dom_ids
    expect_no_horizontal_overflow

    page.current_window.resize_to(390, 844)
    expect_no_horizontal_overflow

    sign_in_through_google(submitter)
    page.current_window.resize_to(1280, 900)
    visit "/supporting_documents"
    attach_file "file", xml_one, make_visible: true
    expect(page).to have_field("Legenda de contexto (opcional)")
    fill_in "Legenda de contexto (opcional)", with: long_caption
    expect_unique_dom_ids
    expect_no_horizontal_overflow

    page.current_window.resize_to(390, 844)
    expect_no_horizontal_overflow
  end
end
