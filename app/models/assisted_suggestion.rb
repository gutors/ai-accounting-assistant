class AssistedSuggestion < ApplicationRecord
  TYPES = %w[match exception].freeze
  CONFIDENCES = %w[high attention].freeze
  BASE_EXCEPTION_KINDS = %w[bank_fee accountant_fee].freeze
  REASON_MAX = 240
  DRAFT_OBSERVATION_MAX = 2000
  RefreshOutcome = Data.define(:status, :match_count, :exception_count, :pix_proof_document_ids) do
    def initialize(status:, match_count:, exception_count:, pix_proof_document_ids: [])
      super
    end
  end

  belongs_to :month
  belongs_to :extra_exception_kind, optional: true

  validates :suggestion_type, inclusion: { in: TYPES }
  validates :confidence, inclusion: { in: CONFIDENCES }
  validates :reason, presence: true, length: { maximum: REASON_MAX }

  def self.refresh_for(month)
    return RefreshOutcome.new(status: :closed, match_count: 0, exception_count: 0) if month.closed?

    Refresher.new(month).call
  end

  def self.merge_for_month(month, deterministic_matches:, deterministic_exceptions:)
    Merger.new(month, deterministic_matches:, deterministic_exceptions:).call
  end

  def match_suggestion?
    suggestion_type == "match"
  end

  def exception_suggestion?
    suggestion_type == "exception"
  end

  class Refresher
    def initialize(month)
      @month = month
      @organization = month.organization
    end

    def call
      strong_matches = Suggestion.assign(@organization).select(&:strong?)
      strong_exceptions = ExceptionSuggestion.assign(@organization, match_proposals: strong_matches)

      residual_payments = residual_missing_payments(strong_matches, strong_exceptions)
      residual_docs = residual_unmatched_documents(strong_matches)
      if residual_payments.empty? && residual_docs.empty?
        @month.assisted_suggestions.delete_all
        return RefreshOutcome.new(status: :nothing_pending, match_count: 0, exception_count: 0)
      end
      active_extras = @organization.extra_exception_kinds.where(active: true).order(:id).to_a
      payload = build_payload(residual_payments, residual_docs, active_extras)

      result = call_reader(payload)
      return RefreshOutcome.new(status: :unavailable, match_count: 0, exception_count: 0) unless result.is_a?(AssistedSuggestionReader::Result)

      sanitized = sanitize_result(result, residual_payments, residual_docs, active_extras)
      pix_ids = sanitize_pix_ids(result.pix_proof_document_ids, residual_docs)
      persist(sanitized, pix_proof_document_ids: pix_ids)
    end

    private

    def residual_missing_payments(strong_matches, strong_exceptions)
      taken = {}
      strong_matches.each do |proposal|
        proposal.payments.each { |payment| taken[payment.id] = true }
      end
      strong_exceptions.each do |proposal|
        taken[proposal.payment.id] = true
      end

      Payment.without_catalog(
        Payment.missing_document
          .joins(bank_statement: :month)
          .where(months: { id: @month.id, organization_id: @organization.id })
          .includes(bank_statement: [ :month, { bank_account: :bank } ])
          .order(:id)
      ).reject { |payment| taken[payment.id] }
    end

    def residual_unmatched_documents(strong_matches)
      taken = {}
      strong_matches.each do |proposal|
        proposal.supporting_documents.each { |doc| taken[doc.id] = true }
      end

      @organization.supporting_documents
        .unmatched
        .where(month_id: [ nil, @month.id ])
        .order(:id)
        .reject { |doc| taken[doc.id] }
    end

    def build_payload(payments, documents, active_extras)
      offers = []
      if @organization.bank_fee_exception_active?
        offers << { kind: "bank_fee", name: "Tarifa bancária", justification: ExtraExceptionKind::BASE_JUSTIFICATIONS["Tarifa bancária"] }
      end
      if @organization.accountant_fee_exception_active?
        offers << { kind: "accountant_fee", name: "Honorário do contador", justification: ExtraExceptionKind::BASE_JUSTIFICATIONS["Honorário do contador"] }
      end
      active_extras.each do |extra|
        offers << { extra_exception_kind_id: extra.id, name: extra.name, justification: extra.justification }
      end

      {
        month: @month.year_month,
        accountant: {
          presentation_name: @organization.accountant_presentation_name,
          legal_name: @organization.accountant_legal_name,
          tax_id: @organization.accountant_tax_id,
          pix_key: @organization.accountant_pix_key
        },
        payments: payments.map do |payment|
          {
            id: payment.id,
            occurred_on: payment.occurred_on.iso8601,
            amount_cents: payment.amount_cents,
            history: payment.history,
            bank_account: payment.bank_statement.bank_account.name
          }
        end,
        documents: documents.map do |doc|
          {
            id: doc.id,
            kind: doc.kind,
            document_on: doc.document_on&.iso8601,
            amount_cents: doc.amount_cents,
            payee: doc.payee,
            context_caption: doc.context_caption,
            observation: doc.observation
          }
        end,
        exception_offers: offers
      }
    end

    def call_reader(payload)
      AssistedSuggestionReader.current.suggest(payload)
    rescue StandardError => e
      Rails.logger.info("assisted_suggestion_reader error=#{e.class}")
      AssistedSuggestionReader::Unavailable.new
    end

    def sanitize_result(result, payments, documents, active_extras)
      payment_map = payments.index_by(&:id)
      doc_map = documents.index_by(&:id)
      extra_map = active_extras.index_by(&:id)
      claimed_payments = {}
      claimed_docs = {}
      rows = []

      Array(result.matches).each do |proposal|
        row = sanitize_match(proposal, payment_map, doc_map, claimed_payments, claimed_docs)
        next unless row

        row[:payment_ids].each { |id| claimed_payments[id] = true }
        row[:supporting_document_ids].each { |id| claimed_docs[id] = true }
        rows << row
      end

      Array(result.exceptions).each do |proposal|
        row = sanitize_exception(proposal, payment_map, extra_map, claimed_payments)
        next unless row

        claimed_payments[row[:payment_ids].first] = true
        rows << row
      end

      rows
    end

    def sanitize_match(proposal, payment_map, doc_map, claimed_payments, claimed_docs)
      p_ids = Array(proposal.payment_ids).uniq
      d_ids = Array(proposal.supporting_document_ids).uniq
      return if p_ids.empty? || d_ids.empty?
      return if p_ids.size > 1 && d_ids.size > 1
      return if p_ids.any? { |id| !payment_map.key?(id) || claimed_payments[id] }
      return if d_ids.any? { |id| !doc_map.key?(id) || claimed_docs[id] }

      reason = clean_reason(proposal.reason)
      return unless reason

      sum_payments = p_ids.sum { |id| payment_map[id].amount_cents }
      sum_docs = d_ids.sum { |id| doc_map[id].amount_cents }
      draft = sum_docs < sum_payments ? clean_draft(proposal.draft_observation) : nil

      {
        suggestion_type: "match",
        payment_ids: p_ids.sort,
        supporting_document_ids: d_ids.sort,
        exception_kind: nil,
        extra_exception_kind_id: nil,
        reason: reason,
        draft_observation: draft,
        confidence: clean_confidence(proposal.confidence)
      }
    end

    def sanitize_exception(proposal, payment_map, extra_map, claimed_payments)
      payment_id = proposal.payment_id
      return unless payment_map.key?(payment_id) && !claimed_payments[payment_id]

      reason = clean_reason(proposal.reason)
      return unless reason

      kind = proposal.exception_kind.presence
      extra_id = proposal.extra_exception_kind_id
      return if kind && extra_id

      if extra_id
        return unless extra_map.key?(extra_id)
      elsif kind
        return unless allowed_base_kind?(kind)
      else
        return
      end

      {
        suggestion_type: "exception",
        payment_ids: [ payment_id ],
        supporting_document_ids: [],
        exception_kind: extra_id ? nil : kind,
        extra_exception_kind_id: extra_id,
        reason: reason,
        draft_observation: nil,
        confidence: clean_confidence(proposal.confidence)
      }
    end

    def allowed_base_kind?(kind)
      return @organization.bank_fee_exception_active? if kind == "bank_fee"
      return @organization.accountant_fee_exception_active? if kind == "accountant_fee"

      false
    end

    def clean_reason(value)
      trimmed = value.to_s.squish
      trimmed.slice(0, REASON_MAX) if trimmed.present?
    end

    def clean_confidence(value)
      CONFIDENCES.include?(value) ? value : "attention"
    end

    def sanitize_pix_ids(raw_ids, residual_docs)
      allowed = residual_docs.map(&:id).to_set
      Array(raw_ids).filter_map { |id| id if id.is_a?(Integer) && allowed.include?(id) }.uniq
    end

    def clean_draft(value)
      trimmed = value.to_s.strip
      trimmed.slice(0, DRAFT_OBSERVATION_MAX) if trimmed.present?
    end

    def persist(rows, pix_proof_document_ids: [])
      match_count = rows.count { |row| row[:suggestion_type] == "match" }
      exception_count = rows.count { |row| row[:suggestion_type] == "exception" }
      closed = false

      @month.with_lock do
        if @month.closed?
          closed = true
        else
          @month.assisted_suggestions.delete_all
          rows.each do |row|
            @month.assisted_suggestions.create!(row)
          end
        end
      end

      return RefreshOutcome.new(status: :closed, match_count: 0, exception_count: 0) if closed

      RefreshOutcome.new(
        status: :updated,
        match_count: match_count,
        exception_count: exception_count,
        pix_proof_document_ids: pix_proof_document_ids
      )
    end
  end

  class Merger
    def initialize(month, deterministic_matches:, deterministic_exceptions:)
      @month = month
      @organization = month.organization
      @deterministic_matches = Array(deterministic_matches)
      @deterministic_exceptions = Array(deterministic_exceptions)
    end

    def call
      strong_matches = @deterministic_matches.select(&:strong?)
      weak_matches = @deterministic_matches.reject(&:strong?)
      strong_exceptions = @deterministic_exceptions

      return { matches: @deterministic_matches, exceptions: strong_exceptions } if @month.closed?

      records = @month.assisted_suggestions.includes(:extra_exception_kind).order(:id).to_a
      return { matches: @deterministic_matches, exceptions: strong_exceptions } if records.empty?

      claimed_payments = {}
      claimed_docs = {}
      strong_matches.each do |proposal|
        proposal.payments.each { |payment| claimed_payments[payment.id] = true }
        proposal.supporting_documents.each { |doc| claimed_docs[doc.id] = true }
      end
      strong_exceptions.each do |proposal|
        claimed_payments[proposal.payment.id] = true
      end

      missing_payments = load_missing_payments
      unmatched_docs = load_unmatched_docs
      assisted_matches = []
      assisted_exceptions = []

      records.each do |record|
        if record.match_suggestion?
          suggestion = build_match(record, missing_payments, unmatched_docs, claimed_payments, claimed_docs)
          next unless suggestion

          suggestion.payments.each { |payment| claimed_payments[payment.id] = true }
          suggestion.supporting_documents.each { |doc| claimed_docs[doc.id] = true }
          assisted_matches << suggestion
        else
          exception = build_exception(record, missing_payments, claimed_payments)
          next unless exception

          claimed_payments[exception.payment.id] = true
          assisted_exceptions << exception
        end
      end

      kept_weak = weak_matches.reject do |proposal|
        proposal.payments.any? { |payment| claimed_payments[payment.id] } ||
          proposal.supporting_documents.any? { |doc| claimed_docs[doc.id] }
      end

      {
        matches: strong_matches + assisted_matches + kept_weak,
        exceptions: strong_exceptions + assisted_exceptions
      }
    end

    private

    def load_missing_payments
      Payment.without_catalog(
        Payment.missing_document
          .joins(bank_statement: :month)
          .where(months: { id: @month.id, organization_id: @organization.id })
          .includes(bank_statement: [ :month, { bank_account: :bank } ])
      ).index_by(&:id)
    end

    def load_unmatched_docs
      @organization.supporting_documents
        .unmatched
        .where(month_id: [ nil, @month.id ])
        .index_by(&:id)
    end

    def build_match(record, missing_payments, unmatched_docs, claimed_payments, claimed_docs)
      p_ids = record.payment_ids
      d_ids = record.supporting_document_ids
      return if p_ids.empty? || d_ids.empty?
      return if p_ids.size > 1 && d_ids.size > 1
      return if p_ids.any? { |id| !missing_payments.key?(id) || claimed_payments[id] }
      return if d_ids.any? { |id| !unmatched_docs.key?(id) || claimed_docs[id] }

      payments = p_ids.map { |id| missing_payments[id] }.sort_by(&:id)
      documents = d_ids.map { |id| unmatched_docs[id] }.sort_by(&:id)
      sum_payments = payments.sum(&:amount_cents)
      sum_docs = documents.sum(&:amount_cents)
      draft = sum_docs < sum_payments ? record.draft_observation : nil

      Suggestion.new(
        payments: payments,
        supporting_documents: documents,
        rank: :assisted,
        reason: record.reason,
        draft_observation: draft,
        assisted: true,
        confidence: record.confidence
      )
    end

    def build_exception(record, missing_payments, claimed_payments)
      payment_id = record.payment_ids.first
      return unless payment_id && missing_payments.key?(payment_id) && !claimed_payments[payment_id]

      if record.extra_exception_kind_id
        extra = record.extra_exception_kind
        return unless extra&.active? && extra.organization_id == @organization.id

        ExceptionSuggestion.new(
          payment: missing_payments[payment_id],
          kind: nil,
          extra_exception_kind_id: extra.id,
          label: extra.name,
          reason: record.reason,
          assisted: true,
          confidence: record.confidence
        )
      elsif record.exception_kind == "bank_fee" && @organization.bank_fee_exception_active?
        ExceptionSuggestion.new(
          payment: missing_payments[payment_id],
          kind: "bank_fee",
          label: "Tarifa bancária",
          reason: record.reason,
          assisted: true,
          confidence: record.confidence
        )
      elsif record.exception_kind == "accountant_fee" && @organization.accountant_fee_exception_active?
        ExceptionSuggestion.new(
          payment: missing_payments[payment_id],
          kind: "accountant_fee",
          label: "Honorário do contador",
          reason: record.reason,
          assisted: true,
          confidence: record.confidence
        )
      end
    end
  end

  private_constant :Refresher, :Merger
end
