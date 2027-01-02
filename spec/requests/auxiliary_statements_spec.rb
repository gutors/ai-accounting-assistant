require "rails_helper"

RSpec.describe "Auxiliary statements", type: :request do
  include ActiveJob::TestHelper
  def open_with_account(compe: "001", name: "Conta Principal")
    account, organization = plant_coordinator
    sign_in_as(account, organization: organization)
    bank_account = BankAccount.create_for(organization: organization, name: name, compe: compe)
    post "/months", params: { year_month: "2026-05" }
    month = organization.months.find_by!(year_month: "2026-05")
    [ account, organization, month, bank_account ]
  end

  def aux_fold(body)
    page_doc(body).at_css("details#month-auxiliary-statements.aux-fold")
  end

  def pdf_upload(name: "rende-facil.pdf", bytes: "pdf-bytes")
    upload_path(name, bytes, "application/pdf")
  end

  it "GET /months/2026-05 with no auxiliary statements renders collapsed aux-fold below Contas bancárias before and after confirmation" do
    _account, organization, month, bank_account = open_with_account

    get "/months/2026-05"

    fold = aux_fold(response.body)
    expect(fold).to be_present
    expect(fold.has_attribute?("open")).to eq(false)
    expect(fold.at_css("summary").text).to include("Extratos auxiliares", "nenhum ainda")
    expect(response.body.index("Contas bancárias")).to be < response.body.index('id="month-auxiliary-statements"')
    expect(page_doc(response.body).css("details.month-fold")).to be_empty

    BankStatement.import(month: month, bank_account: bank_account, pdf: statement_pdf, spreadsheet: bb_xlsx)
    month.confirm_accounts
    get "/months/2026-05"

    fold = aux_fold(response.body)
    expect(fold).to be_present
    expect(fold.has_attribute?("open")).to eq(false)
    expect(fold.at_css("summary").text).to include("Extratos auxiliares", "nenhum ainda")
    expect(page_doc(response.body).css("details.month-fold").size).to eq(3)
  end

  it "POST attaches linked and general PDFs with zero movements, toast, clickable link, and Drive path preview" do
    _account, _organization, month, bank_account = open_with_account(name: "Banco do Brasil")

    post "/months/2026-05/auxiliary_statements", params: {
      label: "BB Rende Fácil",
      bank_account_id: bank_account.id,
      pdf: statement_pdf
    }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/months/2026-05")
    expect(month.auxiliary_statements.count).to eq(1)
    expect(Inflow.count).to eq(0)
    expect(Payment.count).to eq(0)

    follow_redirect!
    expect(toast_node(response.body)["data-toast-kind"]).to eq("success")
    expect(toast_message(response.body)).to include("BB Rende Fácil")

    fold = aux_fold(response.body)
    expect(fold.has_attribute?("open")).to eq(true)
    aux = month.auxiliary_statements.first
    item = row(response.body, "auxiliary-statement", auxiliary_statement_id: aux.id)
    expect(item.text).to include("BB Rende Fácil", "Banco do Brasil", "Anexado")
    expect(item.text).to include("extratos/extrato-banco-do-brasil-bb-rende-facil.pdf")
    pdf_link = item.at_css('[data-cell="file"] a')
    expect(pdf_link).to be_present
    expect(pdf_link.text.strip).to eq("extrato-maio-2026.pdf")

    get pdf_link["href"]
    expect(response).to have_http_status(:found).or have_http_status(:ok)

    post "/months/2026-05/auxiliary_statements", params: {
      auxiliary_statement: {
        label: "Rendimento Poupança",
        bank_account_id: "",
        pdf: pdf_upload(name: "poupanca.pdf", bytes: "poupanca-bytes")
      }
    }

    expect(response).to have_http_status(:found)
    get "/months/2026-05"
    general = month.auxiliary_statements.find_by!(label: "Rendimento Poupança")
    general_row = row(response.body, "auxiliary-statement", auxiliary_statement_id: general.id)
    expect(general_row.text).to include("Rendimento Poupança", "Geral do mês", "Anexado")
    expect(general_row.text).to include("extratos/extrato-rendimento-poupanca.pdf")
  end

  it "POST rejects invalid inputs with 422, notice, open aux-fold, and zero persisted rows" do
    _account, _organization, month, bank_account = open_with_account

    post "/months/2026-05/auxiliary_statements", params: { label: "BB Rende Fácil" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("Envie o arquivo PDF")
    expect(aux_fold(response.body).has_attribute?("open")).to eq(true)

    post "/months/2026-05/auxiliary_statements", params: { label: "BB Rende Fácil", pdf: bb_csv }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("O extrato auxiliar deve ser um arquivo PDF")
    expect(aux_fold(response.body).has_attribute?("open")).to eq(true)

    post "/months/2026-05/auxiliary_statements", params: { label: "BB Rende Fácil", pdf: bb_xlsx }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("O extrato auxiliar deve ser um arquivo PDF")

    jpeg = upload_path("foto.jpg", "jpeg-bytes", "image/jpeg")
    post "/months/2026-05/auxiliary_statements", params: { label: "BB Rende Fácil", pdf: jpeg }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("O extrato auxiliar deve ser um arquivo PDF")

    post "/months/2026-05/auxiliary_statements", params: { label: "BB Rende Fácil", pdf: oversized_pdf }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("Cada arquivo pode ter no máximo 10 MB")

    post "/months/2026-05/auxiliary_statements", params: { label: "   ", pdf: statement_pdf }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("Informe o nome do extrato auxiliar")

    post "/months/2026-05/auxiliary_statements", params: { label: "A" * 101, pdf: statement_pdf }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("O nome do extrato auxiliar pode ter no máximo 100 caracteres")

    expect(month.auxiliary_statements.count).to eq(0)

    post "/months/2026-05/auxiliary_statements", params: {
      label: "BB Rende Fácil", bank_account_id: bank_account.id, pdf: statement_pdf
    }
    expect(response).to have_http_status(:found)

    post "/months/2026-05/auxiliary_statements", params: {
      label: "bb rende facil", bank_account_id: bank_account.id, pdf: statement_pdf
    }
    expect(response).to have_http_status(:unprocessable_content)
    expect(aux_fold(response.body).has_attribute?("open")).to eq(true)
    expect(month.auxiliary_statements.count).to eq(1)

    month.update!(closed: true)
    post "/months/2026-05/auxiliary_statements", params: { label: "Outro", pdf: statement_pdf }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("Mês fechado")
    expect(month.auxiliary_statements.count).to eq(1)
  end

  it "PATCH replaces PDF and metadata on open month and rejects invalid file or closed month keeping previous PDF" do
    _account, _organization, month, bank_account = open_with_account
    aux = AuxiliaryStatement.attach(
      month: month,
      label: "BB Rende Fácil",
      bank_account: bank_account,
      pdf: pdf_upload(name: "v1.pdf", bytes: "first-bytes")
    )

    patch "/months/2026-05/auxiliary_statements/#{aux.id}", params: {
      pdf: pdf_upload(name: "v2.pdf", bytes: "second-bytes"),
      label: "Rende Fácil Atualizado"
    }

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/months/2026-05")
    follow_redirect!
    expect(toast_node(response.body)["data-toast-kind"]).to eq("success")
    expect(toast_message(response.body)).to include("Rende Fácil Atualizado")
    expect(aux.reload.pdf.filename.to_s).to eq("v2.pdf")
    expect(aux.pdf.download).to eq("second-bytes")

    patch "/months/2026-05/auxiliary_statements/#{aux.id}", params: { pdf: bb_csv }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("O extrato auxiliar deve ser um arquivo PDF")
    expect(aux.reload.pdf.download).to eq("second-bytes")

    month.update!(closed: true)
    patch "/months/2026-05/auxiliary_statements/#{aux.id}", params: {
      pdf: pdf_upload(name: "v3.pdf", bytes: "third-bytes")
    }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("Mês fechado")
    expect(aux.reload.pdf.download).to eq("second-bytes")
  end

  it "DELETE removes auxiliary statement and purges PDF on open month and refuses on closed month" do
    _account, _organization, month, _bank_account = open_with_account
    open_aux = AuxiliaryStatement.attach(month: month, label: "BB Rende Fácil", pdf: statement_pdf)
    blob_id = open_aux.pdf.blob.id

    perform_enqueued_jobs do
      delete "/months/2026-05/auxiliary_statements/#{open_aux.id}"
    end

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/months/2026-05")
    expect(AuxiliaryStatement.exists?(open_aux.id)).to be(false)
    expect(ActiveStorage::Blob.exists?(blob_id)).to be(false)
    follow_redirect!
    expect(toast_node(response.body)["data-toast-kind"]).to eq("success")
    expect(toast_message(response.body)).to include("BB Rende Fácil")

    kept = AuxiliaryStatement.attach(month: month, label: "Fundo Reserva", pdf: statement_pdf)
    month.update!(closed: true)

    delete "/months/2026-05/auxiliary_statements/#{kept.id}"

    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq("Mês fechado")
    expect(AuxiliaryStatement.exists?(kept.id)).to be(true)
  end

  it "GET closed month shows persisted auxiliary PDF links and omits attach, replace, and remove controls" do
    _account, _organization, month, bank_account = open_with_account
    aux = AuxiliaryStatement.attach(
      month: month,
      label: "BB Rende Fácil",
      bank_account: bank_account,
      pdf: statement_pdf
    )
    month.update!(closed: true, accounts_confirmed: true)

    get "/months/2026-05"

    expect(response).to have_http_status(:ok)
    fold = aux_fold(response.body)
    expect(fold.has_attribute?("open")).to eq(true)
    item = row(response.body, "auxiliary-statement", auxiliary_statement_id: aux.id)
    expect(item.at_css('[data-cell="file"] a')).to be_present
    expect(fold.text).not_to include("Adicionar extrato auxiliar")
    expect(fold.css('form[method="post"]')).to be_empty
    expect(fold.at_css('input[type="file"]')).to be_nil
  end

  it "enforces authentication (302), submitter exclusion (404), and organization scoping (404)" do
    coord_a, org_a, month_a, account_a = open_with_account
    aux_a = AuxiliaryStatement.attach(month: month_a, label: "BB Rende Fácil", bank_account: account_a, pdf: statement_pdf)

    # Unauthenticated -> 302 /login
    delete "/session"
    post "/months/2026-05/auxiliary_statements", params: { label: "Teste", pdf: statement_pdf }
    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/login")

    patch "/months/2026-05/auxiliary_statements/#{aux_a.id}", params: { label: "Novo" }
    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/login")

    delete "/months/2026-05/auxiliary_statements/#{aux_a.id}"
    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/login")

    # Submitter -> 404
    submitter, _ = plant_submitter(organization: org_a)
    sign_in_as(submitter, organization: org_a)

    post "/months/2026-05/auxiliary_statements", params: { label: "Teste", pdf: statement_pdf }
    expect(response).to have_http_status(:not_found)

    patch "/months/2026-05/auxiliary_statements/#{aux_a.id}", params: { label: "Novo" }
    expect(response).to have_http_status(:not_found)

    delete "/months/2026-05/auxiliary_statements/#{aux_a.id}"
    expect(response).to have_http_status(:not_found)

    # Coordinator of another org -> 404
    org_b = create_organization!(name: "ONG Sul")
    Access.create!(account: coord_a, organization: org_b, kind: :coordinator)
    sign_in_as(coord_a, organization: org_b)

    # Other org's month (not opened in org_b)
    post "/months/2026-05/auxiliary_statements", params: { label: "Teste", pdf: statement_pdf }
    expect(response).to have_http_status(:not_found)

    # Open 2026-05 in org_b, then target org_a's bank account and auxiliary statement
    post "/months", params: { year_month: "2026-05" }

    post "/months/2026-05/auxiliary_statements", params: {
      label: "Invasao", bank_account_id: account_a.id, pdf: statement_pdf
    }
    expect(response).to have_http_status(:not_found)

    patch "/months/2026-05/auxiliary_statements/#{aux_a.id}", params: { label: "Hackeado" }
    expect(response).to have_http_status(:not_found)

    delete "/months/2026-05/auxiliary_statements/#{aux_a.id}"
    expect(response).to have_http_status(:not_found)

    expect(AuxiliaryStatement.count).to eq(1)
    expect(aux_a.reload.label).to eq("BB Rende Fácil")
  end

  it "DELETE /months/2026-05 discards a never-sent open month with attached auxiliary statements" do
    _account, organization, month, bank_account = open_with_account
    aux = AuxiliaryStatement.attach(month: month, label: "BB Rende Fácil", bank_account: bank_account, pdf: statement_pdf)

    delete "/months/2026-05"

    expect(response).to have_http_status(:found)
    expect(response).to redirect_to("/")
    expect(organization.months.find_by(year_month: "2026-05")).to be_nil
    expect(AuxiliaryStatement.exists?(aux.id)).to be(false)
  end

  it "POST close and POST restore send attached auxiliary PDFs to the Drive writer and preserve them on the closed month" do
    _account, organization, month, bank_account = open_with_account(name: "Banco do Brasil")
    ready_to_close!(organization)
    statement = BankStatement.create!(month: month, bank_account: bank_account)
    attach_statement_files(statement)

    linked = AuxiliaryStatement.attach(
      month: month,
      label: "Rende Fácil",
      bank_account: bank_account,
      pdf: pdf_upload(name: "rende.pdf", bytes: "rende-pdf-bytes")
    )
    general = AuxiliaryStatement.attach(
      month: month,
      label: "Rendimento Poupança",
      bank_account: nil,
      pdf: pdf_upload(name: "poupanca.pdf", bytes: "poupanca-pdf-bytes")
    )

    post "/months/2026-05/close"

    expect(response).to have_http_status(:found)
    expect(month.reload).to be_closed
    expect(month.auxiliary_statements.pluck(:id)).to match_array([ linked.id, general.id ])
    expect(writer_files["extratos/extrato-banco-do-brasil-rende-facil.pdf"]).to eq("rende-pdf-bytes")
    expect(writer_files["extratos/extrato-rendimento-poupanca.pdf"]).to eq("poupanca-pdf-bytes")

    calls_before_restore = writer.calls.size
    post "/months/2026-05/restore"

    expect(response).to have_http_status(:found)
    expect(writer.calls.size).to eq(calls_before_restore + 1)
    expect(writer_files["extratos/extrato-banco-do-brasil-rende-facil.pdf"]).to eq("rende-pdf-bytes")
    expect(writer_files["extratos/extrato-rendimento-poupanca.pdf"]).to eq("poupanca-pdf-bytes")
  end

  it "pre-lists expected auxiliary in aviso with 1-click attach, transitions to Anexado, and reverts on remove" do
    _account, _organization, month, bank_account = open_with_account(name: "Banco do Brasil")
    bank_account.apply_from(expected_auxiliary_statements: [ "BB Rende Fácil" ])

    get "/months/2026-05"

    fold = aux_fold(response.body)
    expect(fold.has_attribute?("open")).to eq(true)
    expect(fold.at_css("summary").text).to include("1 esperado")
    expected_rows = rows(response.body, "auxiliary-statement")
    expect(expected_rows.size).to eq(1)
    expected_row = expected_rows.first
    expect(expected_row["data-status"]).to eq("expected")
    expect(expected_row.text).to include("BB Rende Fácil", "Banco do Brasil", "Esperado")
    status_node = expected_row.at_css('[data-cell="status"] p')
    expect(status_node["class"]).to include("text-aviso")
    expect(status_node["class"]).not_to include("text-margem")
    expect(expected_row["class"]).not_to include("is-block")

    quick_form = expected_row.at_css('form[action="/months/2026-05/auxiliary_statements"]')
    expect(quick_form).to be_present
    expect(quick_form.at_css('input[name="label"]')["value"]).to eq("BB Rende Fácil")
    expect(quick_form.at_css('input[name="bank_account_id"]')["value"]).to eq(bank_account.id.to_s)
    expect(quick_form.at_css('input[type="file"][name="pdf"]')).to be_present

    post "/months/2026-05/auxiliary_statements", params: {
      label: "BB Rende Fácil",
      bank_account_id: bank_account.id,
      pdf: statement_pdf
    }
    expect(response).to have_http_status(:found)

    get "/months/2026-05"
    attached_rows = rows(response.body, "auxiliary-statement")
    expect(attached_rows.size).to eq(1)
    expect(attached_rows.first["data-status"]).to eq("attached")
    expect(attached_rows.first.text).to include("BB Rende Fácil", "Anexado")
    expect(attached_rows.first.text).not_to include("Esperado")

    aux = month.auxiliary_statements.find_by!(label: "BB Rende Fácil")
    delete "/months/2026-05/auxiliary_statements/#{aux.id}"
    expect(response).to have_http_status(:found)

    get "/months/2026-05"
    reverted_rows = rows(response.body, "auxiliary-statement")
    expect(reverted_rows.size).to eq(1)
    expect(reverted_rows.first["data-status"]).to eq("expected")
    expect(reverted_rows.first.text).to include("BB Rende Fácil", "Esperado")
  end

  it "unattached expected auxiliary never blocks close and is omitted on closed month view" do
    _account, organization, month, bank_account = open_with_account(name: "Banco do Brasil")
    ready_to_close!(organization)
    bank_account.apply_from(expected_auxiliary_statements: [ "BB Rende Fácil", "Fundo Reserva" ])
    statement = BankStatement.create!(month: month, bank_account: bank_account)
    attach_statement_files(statement)
    attached = AuxiliaryStatement.attach(
      month: month,
      label: "Fundo Reserva",
      bank_account: bank_account,
      pdf: statement_pdf
    )

    post "/months/2026-05/close"

    expect(response).to have_http_status(:found)
    expect(month.reload).to be_closed

    get "/months/2026-05"
    listed = rows(response.body, "auxiliary-statement")
    expect(listed.size).to eq(1)
    expect(listed.first["data-auxiliary-statement-id"]).to eq(attached.id.to_s)
    expect(listed.first.text).to include("Fundo Reserva", "Anexado")
    expect(aux_fold(response.body).text).not_to include("BB Rende Fácil")
    expect(aux_fold(response.body).text).not_to include("Esperado")
  end

  it "PATCH supports clearing bank_account_id to Geral do mês, rejects foreign bank_account_id with 404, and rejects duplicate package_slug with 422" do
    _account, _organization, month, bank_account = open_with_account(name: "Banco do Brasil")
    other_org = create_organization!(name: "Outra ONG")
    foreign_account = BankAccount.create_for(organization: other_org, name: "Conta Alheia", compe: "001")

    first = AuxiliaryStatement.attach(
      month: month,
      label: "BB Rende Fácil",
      bank_account: bank_account,
      pdf: pdf_upload(name: "first.pdf", bytes: "first-bytes")
    )
    second = AuxiliaryStatement.attach(
      month: month,
      label: "Rendimento Poupança",
      bank_account: nil,
      pdf: pdf_upload(name: "second.pdf", bytes: "second-bytes")
    )

    patch "/months/2026-05/auxiliary_statements/#{first.id}", params: { bank_account_id: foreign_account.id }
    expect(response).to have_http_status(:not_found)
    expect(first.reload.bank_account_id).to eq(bank_account.id)

    patch "/months/2026-05/auxiliary_statements/#{first.id}", params: {
      label: "Rendimento Poupança",
      bank_account_id: ""
    }
    expect(response).to have_http_status(:unprocessable_content)
    expect(error_notice_text(response.body)).to eq(AuxiliaryStatement::DUPLICATE_SLUG)
    expect(first.reload.bank_account_id).to eq(bank_account.id)
    expect(first.label).to eq("BB Rende Fácil")
    expect(first.pdf.download).to eq("first-bytes")

    patch "/months/2026-05/auxiliary_statements/#{first.id}", params: { bank_account_id: "" }
    expect(response).to have_http_status(:found)
    expect(first.reload.bank_account_id).to be_nil
    expect(first.package_slug).to eq("bb-rende-facil")
    expect(second.reload.label).to eq("Rendimento Poupança")
  end
end
