class MonthAnalysis < ApplicationRecord
  STATUSES = %w[queued running completed failed].freeze
  UNAVAILABLE_MESSAGE = "Análise indisponível no momento. O fechamento manual e as sugestões determinísticas seguem normalmente."

  belongs_to :month

  validates :status, inclusion: { in: STATUSES }

  def in_progress?
    %w[queued running].include?(status)
  end

  def completed?
    status == "completed"
  end

  def failed?
    status == "failed"
  end

  def self.enqueue_for(month)
    analysis = month.month_analysis || month.build_month_analysis
    if month.closed?
      analysis.errors.add(:base, Month::CLOSED)
      return analysis
    end

    analysis.assign_attributes(
      status: "queued",
      error_message: nil,
      started_at: nil,
      finished_at: nil,
      pix_flagged_count: 0
    )
    analysis.save!
    MonthAnalysisJob.perform_later(analysis.id)
    analysis
  end

  def self.perform_for(analysis_id)
    analysis = find_by(id: analysis_id)
    return unless analysis

    month = analysis.month
    if month.closed?
      analysis.update!(status: "failed", error_message: Month::CLOSED, finished_at: Time.current)
      return analysis
    end

    analysis.update!(status: "running", started_at: Time.current, error_message: nil)
    outcome = AssistedSuggestion.refresh_for(month)

    if outcome.status == :unavailable
      analysis.update!(
        status: "failed",
        error_message: UNAVAILABLE_MESSAGE,
        finished_at: Time.current
      )
      return analysis
    end

    flagged = flag_pix_proofs(month, outcome.pix_proof_document_ids)
    analysis.update!(
      status: "completed",
      pix_flagged_count: flagged,
      error_message: nil,
      finished_at: Time.current
    )
    analysis
  rescue StandardError => e
    Rails.logger.info("month_analysis error=#{e.class}")
    analysis&.update(
      status: "failed",
      error_message: UNAVAILABLE_MESSAGE,
      finished_at: Time.current
    )
    analysis
  end

  def self.flag_pix_proofs(month, document_ids)
    ids = Array(document_ids).uniq
    return 0 if ids.empty?

    month.organization.supporting_documents
      .unmatched
      .where(month_id: [ nil, month.id ], id: ids)
      .update_all(triage_status: "pix_proof")
  end

  def self.confirm_ready_for(month)
    return { error: Month::CLOSED, matches: 0, exceptions: 0 } if month.closed?

    ready = ReviewBlocks.new(month).call.ready_items
    confirmed_matches = 0
    confirmed_exceptions = 0

    transaction do
      ready.each do |item|
        if item.item_kind == "match"
          next unless item.payments.all? { |payment| payment.reload.missing_document? }
          next unless item.documents.all? { |doc| doc.reload.match_id.nil? }

          match = Match.confirm(
            month: month,
            payments: item.payments,
            supporting_documents: item.documents,
            observation: item.draft_observation
          )
          confirmed_matches += 1 if match.errors.empty?
        else
          payment = item.payments.first
          next unless payment&.reload&.missing_document?

          payment.mark_document_exception(
            item.exception_kind,
            extra_exception_kind_id: item.extra_exception_kind_id
          )
          confirmed_exceptions += 1 if payment.errors.empty?
        end
      end
    end

    { error: nil, matches: confirmed_matches, exceptions: confirmed_exceptions }
  end

  def self.confirm_item_for(
    month,
    item_kind:,
    payment_ids:,
    supporting_document_ids: [],
    observation: nil,
    exception_kind: nil,
    extra_exception_kind_id: nil
  )
    return { ok: false, error: Month::CLOSED } if month.closed?

    p_ids = Array(payment_ids).map(&:to_i).reject(&:zero?).uniq
    payments = Payment.joins(:bank_statement).where(bank_statements: { month_id: month.id }, id: p_ids).to_a
    return { ok: false, error: Match::NO_PAYMENTS } if p_ids.empty? || payments.size != p_ids.size

    if item_kind.to_s == "match"
      d_ids = Array(supporting_document_ids).map(&:to_i).reject(&:zero?).uniq
      documents = month.organization.supporting_documents.where(id: d_ids).to_a
      return { ok: false, error: Match::NO_DOCUMENTS } if d_ids.empty? || documents.size != d_ids.size

      match = Match.confirm(
        month: month,
        payments: payments,
        supporting_documents: documents,
        observation: observation
      )
      return { ok: false, error: match.errors[:base].first } if match.errors.any?

      { ok: true, kind: "match", error: nil }
    elsif item_kind.to_s == "exception"
      payment = payments.first
      payment.mark_document_exception(
        exception_kind.presence,
        extra_exception_kind_id: extra_exception_kind_id.presence
      )
      return { ok: false, error: payment.errors[:base].first } if payment.errors.any?

      { ok: true, kind: "exception", error: nil }
    else
      { ok: false, error: Payment::UNKNOWN_KIND }
    end
  end
end
