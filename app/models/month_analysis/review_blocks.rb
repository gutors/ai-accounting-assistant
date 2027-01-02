class MonthAnalysis
  class ReviewBlocks
    PIX_ATTENTION_REASON = "Inclui comprovante de transferência/Pix; revise antes de confirmar."
    DETERMINISTIC_MATCH_REASON = "Valor exato conferido."
    DETERMINISTIC_EXCEPTION_REASON = "Identificado pelo cadastro do contador."

    Item = Data.define(
      :item_kind,
      :payments,
      :documents,
      :exception_kind,
      :extra_exception_kind_id,
      :label,
      :reason,
      :draft_observation,
      :source
    )
    MissingItem = Data.define(:payment, :hint)
    Result = Data.define(:ready_items, :attention_items, :missing_items, :pix_proof_documents)

    def initialize(month)
      @month = month
      @organization = month.organization
    end

    def call
      return Result.new(ready_items: [], attention_items: [], missing_items: [], pix_proof_documents: []) if @month.closed?

      deterministic_matches = Suggestion.assign(@organization)
      strong_matches = deterministic_matches.select(&:strong?)
      strong_exceptions = ExceptionSuggestion.assign(@organization, match_proposals: strong_matches)
      merged = AssistedSuggestion.merge_for_month(
        @month,
        deterministic_matches: deterministic_matches,
        deterministic_exceptions: strong_exceptions
      )

      ready_items = []
      attention_items = []
      covered_payments = {}

      merged[:matches].each do |proposal|
        next unless proposal.strong? || proposal.assisted?
        next unless proposal.payments.all? { |payment| payment.bank_statement.month_id == @month.id }

        proposal.payments.each { |payment| covered_payments[payment.id] = true }
        item = build_match_item(proposal)
        if ready_match?(proposal)
          ready_items << item
        else
          attention_items << item
        end
      end

      merged[:exceptions].each do |proposal|
        next unless proposal.payment.bank_statement.month_id == @month.id

        covered_payments[proposal.payment.id] = true
        item = build_exception_item(proposal)
        if ready_exception?(proposal)
          ready_items << item
        else
          attention_items << item
        end
      end

      missing_items = remaining_missing_payments(covered_payments).map do |payment|
        MissingItem.new(payment: payment, hint: missing_hint(payment))
      end

      pix_proof_documents = @organization.supporting_documents
        .unmatched
        .pix_proofs
        .where(month_id: [ nil, @month.id ])
        .order(document_on: :desc, id: :desc)
        .to_a

      Result.new(
        ready_items: ready_items,
        attention_items: attention_items,
        missing_items: missing_items,
        pix_proof_documents: pix_proof_documents
      )
    end

    private

    def build_match_item(proposal)
      has_pix = proposal.supporting_documents.any?(&:pix_proof?)
      reason = proposal.reason.presence || (has_pix ? PIX_ATTENTION_REASON : DETERMINISTIC_MATCH_REASON)
      reason = "#{reason} #{PIX_ATTENTION_REASON}" if has_pix && proposal.reason.present?

      Item.new(
        item_kind: "match",
        payments: proposal.payments,
        documents: proposal.supporting_documents,
        exception_kind: nil,
        extra_exception_kind_id: nil,
        label: nil,
        reason: reason,
        draft_observation: proposal.draft_observation,
        source: proposal.assisted? ? :assisted : :deterministic
      )
    end

    def build_exception_item(proposal)
      Item.new(
        item_kind: "exception",
        payments: [ proposal.payment ],
        documents: [],
        exception_kind: proposal.kind,
        extra_exception_kind_id: proposal.extra_exception_kind_id,
        label: proposal.label,
        reason: proposal.reason.presence || DETERMINISTIC_EXCEPTION_REASON,
        draft_observation: nil,
        source: proposal.assisted? ? :assisted : :deterministic
      )
    end

    def ready_match?(proposal)
      return false if proposal.supporting_documents.any?(&:pix_proof?)

      sum_payments = proposal.payments.sum(&:amount_cents)
      sum_docs = proposal.supporting_documents.sum(&:amount_cents)
      return false if sum_docs < sum_payments

      return true if proposal.strong?

      proposal.assisted? && proposal.confidence == "high"
    end

    def ready_exception?(proposal)
      return true unless proposal.assisted?

      proposal.confidence == "high"
    end

    def remaining_missing_payments(covered_payments)
      Payment.without_catalog(
        Payment.missing_document
          .joins(bank_statement: :month)
          .where(months: { id: @month.id, organization_id: @organization.id })
          .includes(bank_statement: [ :month, { bank_account: :bank } ])
          .order(:occurred_on, :id)
      ).reject { |payment| covered_payments[payment.id] }
    end

    def missing_hint(payment)
      if payment.history.to_s.match?(/tarifa|pacote|cesta/i)
        "Verificar se é tarifa bancária ou anexar comprovante"
      else
        "Buscar nota fiscal ou recibo deste pagamento"
      end
    end
  end
end
