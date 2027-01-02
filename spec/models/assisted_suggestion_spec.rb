require "rails_helper"

RSpec.describe AssistedSuggestion, type: :model do
  let(:planted) { plant_coordinator(email: "coord@exemplo.org", organization_name: "ONG Sugestões") }
  let(:account) { planted.first }
  let(:organization) { planted.last }
  let(:month_pair) { plant_month(organization, year_month: "2026-08") }
  let(:month) { month_pair.first }
  let(:statement) { month_pair.last }

  def plant_doc(payee:, amount:, date: "2026-08-10", context_caption: nil, month_record: nil)
    doc = SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "recibo",
      amount: amount,
      date: date,
      payee: payee,
      context_caption: context_caption,
      photo: photo_jpg("#{payee.parameterize}.jpg")
    )
    doc.update!(month: month_record) if month_record
    doc
  end

  it "runs deterministic engine first and excludes strong matches and accountant_fee from residual pool (criterion 1)" do
    organization.update!(accountant_presentation_name: "Ana", accountant_pix_key: "ana@contabil.org")
    strong_pay = plant_payment(statement, 15000, history: "Pix Padaria Central")
    strong_doc = plant_doc(payee: "Padaria Central", amount: "150,00")

    f2_a = plant_payment(statement, 3100, history: "Pix Parcela 1")
    f2_b = plant_payment(statement, 4200, history: "Pix Parcela 2")
    f2_doc = plant_doc(payee: "Fornecedor 2em1", amount: "73,00")

    det_exc_pay = plant_payment(statement, 61000, history: "Pix ana@contabil.org")

    weak_pay = plant_payment(statement, 20000, history: "Pix Marketplace")
    weak_doc = plant_doc(payee: "Loja Real Ltda", amount: "150,00", context_caption: "Sinal pago por fora")
    greater_pay = plant_payment(statement, 11000, history: "Pix Menor")

    outcome = described_class.refresh_for(month)

    expect(outcome.status).to eq(:updated)
    expect(AssistedSuggestionReader.current.call_count).to eq(1)
    payload = AssistedSuggestionReader.current.calls.first
    payment_ids = payload[:payments].map { |p| p[:id] }
    doc_ids = payload[:documents].map { |d| d[:id] }
    doc_payload = payload[:documents].find { |d| d[:id] == weak_doc.id }

    expect(payment_ids).not_to include(strong_pay.id, f2_a.id, f2_b.id, det_exc_pay.id)
    expect(doc_ids).not_to include(strong_doc.id, f2_doc.id)
    expect(payment_ids).to include(weak_pay.id, greater_pay.id)
    expect(doc_payload[:context_caption]).to eq("Sinal pago por fora")
  end

  it "accepts valid 1:1, 1:N, and N:1 matches and rejects M:N, blank reason, duplicates, and out-of-scope IDs (criterion 2)" do
    p_one_to_n = plant_payment(statement, 30000, history: "Reembolso Cesar")
    d1 = plant_doc(payee: "Posto A", amount: "100,00")
    d2 = plant_doc(payee: "Posto B", amount: "100,00")
    d3 = plant_doc(payee: "Posto C", amount: "100,00")

    p_n1_a = plant_payment(statement, 4100, history: "Pix Parte 1")
    p_n1_b = plant_payment(statement, 6000, history: "Pix Parte 2")
    d_n1 = plant_doc(payee: "Cartório", amount: "100,00")

    p_mn_a = plant_payment(statement, 1100, history: "MN A")
    p_mn_b = plant_payment(statement, 2200, history: "MN B")
    d_mn_a = plant_doc(payee: "MN Doc A", amount: "15,00")
    d_mn_b = plant_doc(payee: "MN Doc B", amount: "15,00")

    p_blank = plant_payment(statement, 5100, history: "Blank reason")
    d_blank = plant_doc(payee: "Blank doc", amount: "50,00")

    other_org = create_organization!(name: "Outra ONG")
    other_stmt = plant_month(other_org, year_month: "2026-08").last
    other_pay = plant_payment(other_stmt, 5000, history: "Outro")

    AssistedSuggestionReader.current.respond(
      matches: [
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_one_to_n.id ],
          supporting_document_ids: [ d1.id, d2.id, d3.id ],
          reason: "Reembolso soma os 3 recibos",
          draft_observation: nil
        ),
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_n1_a.id, p_n1_b.id ],
          supporting_document_ids: [ d_n1.id ],
          reason: "Dois Pix somam o recibo",
          draft_observation: nil
        ),
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_one_to_n.id ],
          supporting_document_ids: [ d_blank.id ],
          reason: "Duplicado deve ser descartado",
          draft_observation: nil
        ),
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_blank.id ],
          supporting_document_ids: [ d1.id ],
          reason: "Documento duplicado deve ser descartado",
          draft_observation: nil
        ),
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_mn_a.id, p_mn_b.id ],
          supporting_document_ids: [ d_mn_a.id, d_mn_b.id ],
          reason: "Forma M:N inválida",
          draft_observation: nil
        ),
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_blank.id ],
          supporting_document_ids: [ d_blank.id ],
          reason: "   ",
          draft_observation: nil
        ),
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ other_pay.id ],
          supporting_document_ids: [ d_blank.id ],
          reason: "Outra org",
          draft_observation: nil
        )
      ]
    )

    outcome = described_class.refresh_for(month)
    expect(outcome.status).to eq(:updated)
    expect(outcome.match_count).to eq(2)
    rows = month.assisted_suggestions.order(:id).to_a
    expect(rows.map(&:payment_ids)).to eq([ [ p_one_to_n.id ], [ p_n1_a.id, p_n1_b.id ].sort ])
    expect(rows[0].supporting_document_ids).to eq([ d1.id, d2.id, d3.id ].sort)
  end

  it "stores draft_observation only when documents sum to less than payments (criterion 3)" do
    p_less = plant_payment(statement, 20000, history: "Pix Cesar")
    d_less = plant_doc(payee: "Fornecedor", amount: "150,00")
    p_eq = plant_payment(statement, 15500, history: "Pix Loja")
    d_eq_a = plant_doc(payee: "Loja A", amount: "100,00")
    d_eq_b = plant_doc(payee: "Loja B", amount: "55,00")

    AssistedSuggestionReader.current.respond(
      matches: [
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_less.id ],
          supporting_document_ids: [ d_less.id ],
          reason: "R" * 300,
          draft_observation: "Sinal pago por fora " + ("x" * 2050)
        ),
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_eq.id ],
          supporting_document_ids: [ d_eq_a.id, d_eq_b.id ],
          reason: "Soma exata 1:N",
          draft_observation: "Desnecessário"
        )
      ]
    )

    described_class.refresh_for(month)
    rows = month.assisted_suggestions.order(:id)
    expect(rows.first.reason.length).to eq(240)
    expect(rows.first.draft_observation.length).to eq(2000)
    expect(rows.second.draft_observation).to be_nil
  end

  it "passes active exception offers and drops inactive, foreign, or conflicting proposals (criterion 4)" do
    organization.update!(bank_fee_exception_active: false, accountant_fee_exception_active: true)
    extra = ExtraExceptionKind.create_for(
      organization: organization,
      name: "Estacionamento",
      justification: "Vaga mensal sem emissão de nota."
    )
    inactive_extra = ExtraExceptionKind.create_for(
      organization: organization,
      name: "Antigo",
      justification: "Desativado."
    )
    inactive_extra.apply_active(false)

    other_org = create_organization!(name: "Outra")
    foreign_extra = ExtraExceptionKind.create_for(
      organization: other_org,
      name: "Outro Tipo",
      justification: "De outra org."
    )

    p_match = plant_payment(statement, 10000, history: "Pix Loja")
    d_match = plant_doc(payee: "Loja", amount: "98,00")
    p_bank = plant_payment(statement, 1500, history: "Tarifa bancária")
    p_extra = plant_payment(statement, 9000, history: "Pix Ronei")
    p_inactive = plant_payment(statement, 2000, history: "Antigo")
    p_foreign = plant_payment(statement, 3000, history: "Foreign")

    AssistedSuggestionReader.current.respond(
      matches: [
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ p_match.id ],
          supporting_document_ids: [ d_match.id ],
          reason: "Valor exato",
          draft_observation: nil
        )
      ],
      exceptions: [
        AssistedSuggestionReader::ExceptionProposal.new(
          payment_id: p_bank.id,
          exception_kind: "bank_fee",
          extra_exception_kind_id: nil,
          reason: "Tarifa desativada"
        ),
        AssistedSuggestionReader::ExceptionProposal.new(
          payment_id: p_extra.id,
          exception_kind: nil,
          extra_exception_kind_id: extra.id,
          reason: "Aluguel de vaga recorrente"
        ),
        AssistedSuggestionReader::ExceptionProposal.new(
          payment_id: p_inactive.id,
          exception_kind: nil,
          extra_exception_kind_id: inactive_extra.id,
          reason: "Tipo inativo"
        ),
        AssistedSuggestionReader::ExceptionProposal.new(
          payment_id: p_foreign.id,
          exception_kind: nil,
          extra_exception_kind_id: foreign_extra.id,
          reason: "Outra org"
        ),
        AssistedSuggestionReader::ExceptionProposal.new(
          payment_id: p_match.id,
          exception_kind: "accountant_fee",
          extra_exception_kind_id: nil,
          reason: "Conflita com match"
        )
      ]
    )

    outcome = described_class.refresh_for(month)
    offers = AssistedSuggestionReader.current.calls.first[:exception_offers]
    expect(offers.map { |o| o[:name] }).to eq([ "Honorário do contador", "Estacionamento" ])
    expect(offers.last[:justification]).to eq("Vaga mensal sem emissão de nota.")
    expect(outcome.exception_count).to eq(1)
    exc = month.assisted_suggestions.find_by!(suggestion_type: "exception")
    expect(exc.payment_ids).to eq([ p_extra.id ])
    expect(exc.extra_exception_kind_id).to eq(extra.id)
  end

  it "never auto-confirms matches or marks exceptions and stays intact when reader is unavailable (criterion 5)" do
    payment = plant_payment(statement, 20000, history: "Pix Teste")
    doc = plant_doc(payee: "Fornecedor", amount: "195,00")

    AssistedSuggestionReader.current.respond(
      matches: [
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ payment.id ],
          supporting_document_ids: [ doc.id ],
          reason: "Mesmo valor",
          draft_observation: nil
        )
      ]
    )
    described_class.refresh_for(month)

    expect(Match.count).to eq(0)
    expect(payment.reload.missing_document?).to be(true)

    AssistedSuggestionReader.current.unavailable!
    outcome = described_class.refresh_for(month)
    expect(outcome.status).to eq(:unavailable)
    expect(month.assisted_suggestions.count).to eq(1)
  end

  it "ignores stale assisted suggestions on read when payments, documents, or offers change (criterion 6)" do
    extra = ExtraExceptionKind.create_for(organization: organization, name: "Estacionamento", justification: "Sem nota.")
    p_match = plant_payment(statement, 10000, history: "Pix Loja")
    d_match = plant_doc(payee: "Loja", amount: "98,00")
    p_exc = plant_payment(statement, 9000, history: "Pix Vaga")

    month.assisted_suggestions.create!(
      suggestion_type: "match",
      payment_ids: [ p_match.id ],
      supporting_document_ids: [ d_match.id ],
      reason: "Mesmo valor"
    )
    month.assisted_suggestions.create!(
      suggestion_type: "exception",
      payment_ids: [ p_exc.id ],
      extra_exception_kind_id: extra.id,
      reason: "Vaga"
    )

    merged_before = described_class.merge_for_month(month, deterministic_matches: [], deterministic_exceptions: [])
    expect(merged_before[:matches].size).to eq(1)
    expect(merged_before[:exceptions].size).to eq(1)

    match = Match.confirm(
      month: month,
      payments: [ p_match ],
      supporting_documents: [ d_match ],
      observation: "Diferença confirmada"
    )
    expect(match.errors.full_messages).to eq([])
    expect(p_match.reload.match_id).to be_present
    extra.apply_active(false)

    merged_after = described_class.merge_for_month(month, deterministic_matches: [], deterministic_exceptions: [])
    expect(merged_after[:matches]).to be_empty
    expect(merged_after[:exceptions]).to be_empty
  end
end
