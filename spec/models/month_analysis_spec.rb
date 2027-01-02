require "rails_helper"

RSpec.describe MonthAnalysis, type: :model do
  include ActiveJob::TestHelper

  let(:planted) { plant_coordinator(email: "coord@exemplo.org", organization_name: "ONG Análise") }
  let(:account) { planted.first }
  let(:organization) { planted.last }
  let(:month_pair) { plant_month(organization, year_month: "2026-08") }
  let(:month) { month_pair.first }
  let(:statement) { month_pair.last }

  def plant_doc(payee:, amount:, triage_status: "document", context_caption: nil)
    doc = SupportingDocument.insert(
      organization: organization,
      account: account,
      kind: "recibo",
      amount: amount,
      date: "2026-08-10",
      payee: payee,
      context_caption: context_caption,
      photo: photo_jpg("#{payee.parameterize}.jpg")
    )
    doc.update!(triage_status: triage_status)
    doc
  end

  it "enqueues MonthAnalysisJob on open month and rejects closed month (criterion 1)" do
    expect {
      analysis = described_class.enqueue_for(month)
      expect(analysis.status).to eq("queued")
      expect(analysis.in_progress?).to be(true)
    }.to have_enqueued_job(MonthAnalysisJob)

    month.update!(closed: true)
    expect {
      closed_analysis = described_class.enqueue_for(month)
      expect(closed_analysis.errors[:base]).to include(Month::CLOSED)
    }.not_to have_enqueued_job(MonthAnalysisJob)
  end

  it "transitions queued -> running -> completed, tags only residual unmatched org Pix proofs, and never auto-confirms (criteria 1-2)" do
    payment = plant_payment(statement, 20000, history: "Pix Marketplace")
    doc = plant_doc(payee: "Loja Real", amount: "210,00")
    pix_doc = plant_doc(payee: "Comprovante Pix", amount: "50,00")

    other_org = create_organization!(name: "Outra ONG")
    other_acc, = plant_coordinator(email: "o@exemplo.org", organization_name: "Outra 2")
    other_doc = SupportingDocument.insert(
      organization: other_org,
      account: other_acc,
      kind: "recibo",
      amount: "50,00",
      date: "2026-08-10",
      payee: "Alheio",
      photo: photo_jpg("alheio.jpg")
    )

    AssistedSuggestionReader.current.respond(
      matches: [
        AssistedSuggestionReader::MatchProposal.new(
          payment_ids: [ payment.id ],
          supporting_document_ids: [ doc.id ],
          reason: "Valor e contexto coerentes",
          draft_observation: nil,
          confidence: "high"
        )
      ],
      pix_proof_document_ids: [ pix_doc.id, other_doc.id ]
    )

    analysis = described_class.enqueue_for(month)
    described_class.perform_for(analysis.id)
    analysis.reload

    expect(analysis.status).to eq("completed")
    expect(analysis.started_at).to be_present
    expect(analysis.finished_at).to be_present
    expect(analysis.pix_flagged_count).to eq(1)
    expect(pix_doc.reload.pix_proof?).to be(true)
    expect(other_doc.reload.pix_proof?).to be(false)
    expect(month.assisted_suggestions.first.confidence).to eq("high")
    expect(Match.count).to eq(0)
    expect(payment.reload.missing_document?).to be(true)
  end

  it "partitions items accurately into Bloco 1, Bloco 2, and Bloco 3 including Pix-in-strong-match (criterion 3)" do
    organization.update!(accountant_presentation_name: "Ana", accountant_pix_key: "ana@contabil.org")

    p_det = plant_payment(statement, 15000, history: "Pix Padaria Central")
    plant_doc(payee: "Padaria Central", amount: "150,00")

    p_det_pix = plant_payment(statement, 12000, history: "Pix Comprovante")
    plant_doc(payee: "Comprovante", amount: "120,00", triage_status: "pix_proof")

    p_det_exc = plant_payment(statement, 61000, history: "Pix ana@contabil.org")

    p_high = plant_payment(statement, 20000, history: "Pix Loja A")
    d_high = plant_doc(payee: "Loja Alpha", amount: "205,00")

    p_less = plant_payment(statement, 30000, history: "Pix Cesar")
    d_less = plant_doc(payee: "Oficina", amount: "250,00")

    p_att_exc = plant_payment(statement, 1800, history: "Tarifa Bancaria")

    p_missing = plant_payment(statement, 4500, history: "Tarifa Pacote")

    month.assisted_suggestions.create!(
      suggestion_type: "match",
      payment_ids: [ p_high.id ],
      supporting_document_ids: [ d_high.id ],
      reason: "Alta confiança",
      confidence: "high"
    )
    month.assisted_suggestions.create!(
      suggestion_type: "match",
      payment_ids: [ p_less.id ],
      supporting_document_ids: [ d_less.id ],
      reason: "Diferença de R$ 50,00",
      draft_observation: "Sinal pago por fora",
      confidence: "high"
    )
    month.assisted_suggestions.create!(
      suggestion_type: "exception",
      payment_ids: [ p_att_exc.id ],
      exception_kind: "bank_fee",
      reason: "Provável tarifa",
      confidence: "attention"
    )

    blocks = MonthAnalysis::ReviewBlocks.new(month).call
    ready_pids = blocks.ready_items.flat_map { |i| i.payments.map(&:id) }
    attention_pids = blocks.attention_items.flat_map { |i| i.payments.map(&:id) }
    missing_pids = blocks.missing_items.map { |i| i.payment.id }

    expect(ready_pids).to contain_exactly(p_det.id, p_det_exc.id, p_high.id)
    expect(attention_pids).to contain_exactly(p_det_pix.id, p_less.id, p_att_exc.id)
    expect(missing_pids).to eq([ p_missing.id ])
    expect(blocks.missing_items.first.hint).to include("tarifa bancária")
  end

  it "confirm_ready_for confirms Bloco 1 atomically and never confirms Bloco 2 (criterion 4)" do
    p_ready = plant_payment(statement, 15000, history: "Pix Padaria")
    plant_doc(payee: "Padaria", amount: "150,00")

    p_att = plant_payment(statement, 30000, history: "Pix Divergente")
    d_att = plant_doc(payee: "Oficina", amount: "250,00")
    month.assisted_suggestions.create!(
      suggestion_type: "match",
      payment_ids: [ p_att.id ],
      supporting_document_ids: [ d_att.id ],
      reason: "Divergência",
      draft_observation: "Sinal",
      confidence: "attention"
    )

    result = described_class.confirm_ready_for(month)
    expect(result[:error]).to be_nil
    expect(result[:matches]).to eq(1)
    expect(p_ready.reload.missing_document?).to be(false)
    expect(p_att.reload.missing_document?).to be(true)
  end

  it "confirm_item_for enforces Match::LESSER and active org exceptions (criterion 5)" do
    p_less = plant_payment(statement, 30000, history: "Pix Divergente")
    d_less = plant_doc(payee: "Oficina", amount: "250,00")

    bad = described_class.confirm_item_for(
      month,
      item_kind: "match",
      payment_ids: [ p_less.id ],
      supporting_document_ids: [ d_less.id ],
      observation: "   "
    )
    expect(bad[:ok]).to be(false)
    expect(bad[:error]).to eq(Match::LESSER)

    good = described_class.confirm_item_for(
      month,
      item_kind: "match",
      payment_ids: [ p_less.id ],
      supporting_document_ids: [ d_less.id ],
      observation: "Sinal pago em dinheiro"
    )
    expect(good[:ok]).to be(true)
    expect(Match.last.observation).to eq("Sinal pago em dinheiro")

    organization.update!(bank_fee_exception_active: false)
    p_exc = plant_payment(statement, 1500, history: "Tarifa")
    bad_exc = described_class.confirm_item_for(
      month,
      item_kind: "exception",
      payment_ids: [ p_exc.id ],
      exception_kind: "bank_fee"
    )
    expect(bad_exc[:ok]).to be(false)
    expect(bad_exc[:error]).to eq(Payment::UNKNOWN_KIND)
  end

  it "marks failed non-blockingly when reader is unavailable and preserves deterministic blocks (criterion 6)" do
    p_det = plant_payment(statement, 15000, history: "Pix Padaria")
    plant_doc(payee: "Padaria", amount: "150,00")
    p_missing = plant_payment(statement, 8000, history: "Pix Desconhecido")

    AssistedSuggestionReader.current.unavailable!
    analysis = described_class.enqueue_for(month)
    described_class.perform_for(analysis.id)

    expect(analysis.reload.status).to eq("failed")
    expect(analysis.error_message).to be_present
    blocks = MonthAnalysis::ReviewBlocks.new(month).call
    expect(blocks.ready_items.flat_map { |i| i.payments.map(&:id) }).to eq([ p_det.id ])
    expect(blocks.missing_items.map { |i| i.payment.id }).to eq([ p_missing.id ])
  end

  it "does not overwrite a concurrently marked exception in confirm_ready_for and marks closed queued analyses failed" do
    p_ready = plant_payment(statement, 15000, history: "Pix Padaria")
    d_ready = plant_doc(payee: "Padaria", amount: "150,00")

    allow(MonthAnalysis::ReviewBlocks).to receive(:new).and_wrap_original do |orig, *args|
      blocks_obj = orig.call(*args)
      allow(blocks_obj).to receive(:call).and_wrap_original do |call_orig|
        res = call_orig.call
        p_ready.mark_document_exception("bank_fee")
        res
      end
      blocks_obj
    end

    result = described_class.confirm_ready_for(month)
    expect(result[:matches]).to eq(0)
    expect(p_ready.reload.bank_fee?).to be(true)
    expect(d_ready.reload.match_id).to be_nil

    month.update!(closed: true)
    analysis = described_class.create!(month: month, status: "queued")
    described_class.perform_for(analysis.id)
    expect(analysis.reload.status).to eq("failed")
    expect(analysis.error_message).to eq(Month::CLOSED)
  end

  it "flags extra Pix proofs even when all payments are deterministically matched" do
    plant_payment(statement, 15000, history: "Pix Padaria")
    plant_doc(payee: "Padaria", amount: "150,00")
    extra_pix = plant_doc(payee: "Comprovante Extra", amount: "40,00")

    AssistedSuggestionReader.current.respond(matches: [], exceptions: [], pix_proof_document_ids: [ extra_pix.id ])
    analysis = described_class.enqueue_for(month)
    described_class.perform_for(analysis.id)

    expect(analysis.reload.status).to eq("completed")
    expect(analysis.pix_flagged_count).to eq(1)
    expect(extra_pix.reload.pix_proof?).to be(true)

    # F9: re-running does not double-count already-flagged pix_proof documents
    rerun = described_class.enqueue_for(month)
    described_class.perform_for(rerun.id)
    expect(rerun.reload.pix_flagged_count).to eq(0)
  end

  it "recovers cleanly from RecordNotUnique during concurrent enqueue_for (F2)" do
    existing = described_class.create!(month: month, status: "running")
    allow(described_class).to receive(:find_by).and_call_original
    allow(described_class).to receive(:find_by).with(month_id: month.id).and_return(nil)

    expect {
      analysis = described_class.enqueue_for(month)
      expect(analysis.id).to eq(existing.id)
      expect(analysis.status).to eq("queued")
    }.to have_enqueued_job(MonthAnalysisJob).with(existing.id)
  end

  it "skips writing suggestions and Pix flags if month closes while reader runs (F3)" do
    payment = plant_payment(statement, 20000, history: "Pix Teste")
    doc = plant_doc(payee: "Comprovante", amount: "190,00")

    allow(AssistedSuggestionReader.current).to receive(:suggest) do
      month.update!(closed: true)
      AssistedSuggestionReader::Result.new(
        matches: [
          AssistedSuggestionReader::MatchProposal.new(
            payment_ids: [ payment.id ],
            supporting_document_ids: [ doc.id ],
            reason: "Stale",
            draft_observation: nil,
            confidence: "high"
          )
        ],
        exceptions: [],
        pix_proof_document_ids: [ doc.id ]
      )
    end

    analysis = described_class.enqueue_for(month)
    described_class.perform_for(analysis.id)

    expect(analysis.reload.status).to eq("failed")
    expect(analysis.error_message).to eq(Month::CLOSED)
    expect(month.assisted_suggestions.count).to eq(0)
    expect(doc.reload.pix_proof?).to be(false)
  end

  it "rejects multiple payment_ids when confirm_item_for marks an exception (F8)" do
    p1 = plant_payment(statement, 1500, history: "Tarifa 1")
    p2 = plant_payment(statement, 1600, history: "Tarifa 2")

    result = described_class.confirm_item_for(
      month,
      item_kind: "exception",
      payment_ids: [ p1.id, p2.id ],
      exception_kind: "bank_fee"
    )

    expect(result[:ok]).to be(false)
    expect(result[:error]).to eq(Payment::UNKNOWN_KIND)
    expect(p1.reload.missing_document?).to be(true)
    expect(p2.reload.missing_document?).to be(true)
  end
end
