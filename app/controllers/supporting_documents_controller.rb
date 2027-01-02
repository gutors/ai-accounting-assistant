class SupportingDocumentsController < ApplicationController
  before_action :require_focused_organization
  before_action :require_coordinator_organization, only: %i[batch identify_batch]

  def index
    load_documents
    render :index, layout: "application"
  end

  def edit
    @document = mutate_document
  end

  def identify_batch
    files = Array(params[:files]).compact_blank
    if files.empty?
      render json: { error: SupportingDocument::IDENTIFY_BATCH_EMPTY }, status: :unprocessable_content
      return
    end
    if files.size > SupportingDocument::IDENTIFY_BATCH_LIMIT
      render json: { error: SupportingDocument::IDENTIFY_BATCH_OVERFLOW }, status: :unprocessable_content
      return
    end

    items = SupportingDocument.identify_batch(organization: focused_organization, files: files)
    render json: { items: items }
  end

  def identify
    photo, xml = SupportingDocument.slot_uploads(params[:file], params[:photo], params[:xml])
    @identification = SupportingDocument.identify(organization: focused_organization, photo:, xml:)
    if @identification.errors.any?
      refuse_insert(@identification.errors[:base].first)
    elsif turbo_stream_refusal?
      render turbo_stream: [
        turbo_stream.replace("identify-preview", partial: "supporting_documents/insert_preview"),
        turbo_stream.replace("identify-book", partial: "supporting_documents/insert_book")
      ]
    else
      load_documents
      render :index, status: :ok
    end
  end

  def create
    photo, xml = SupportingDocument.slot_uploads(params[:file], params[:photo], params[:xml])
    document = SupportingDocument.insert(
      organization: focused_organization,
      account: current_account,
      kind: params[:kind],
      amount: params[:amount],
      date: params[:date],
      payee: params[:payee],
      observation: params[:observation],
      context_caption: params[:context_caption],
      photo: photo,
      xml: xml,
      chave: params[:chave]
    )

    if document.errors.empty?
      finish_insert(ActionToast.document_inserted(document))
    else
      refuse_insert(document.errors[:base].first)
    end
  end

  def batch
    inserted, failure = SupportingDocument.insert_batch(
      organization: focused_organization,
      account: current_account,
      documents: batch_documents,
      batch_caption: params[:batch_caption]
    )
    if failure
      refuse_insert(failure)
    elsif inserted.empty?
      refuse_insert(SupportingDocument::NF_FILES)
    else
      finish_insert(ActionToast.documents_inserted(inserted))
    end
  end

  def update
    @document = mutate_document
    return unless @document

    if submitter_month_locked?(@document)
      render_document_error(SupportingDocument::HAS_MONTH, template: :edit)
      return
    end

    attrs = {}
    %i[kind amount date payee observation context_caption chave].each do |key|
      attrs[key] = params[key] if params.key?(key)
    end
    attrs[:photo] = params[:photo] if params[:photo].present?
    attrs[:xml] = params[:xml] if params[:xml].present?
    @document.apply(**attrs)

    if @document.errors.empty?
      redirect_success("/supporting_documents", ActionToast.document_updated(@document.payee))
    else
      render_document_error(@document.errors[:base].first, template: :edit)
    end
  end

  def sefaz_confirm
    document = mutate_document
    return unless document

    if submitter_month_locked?(document)
      render_document_error(SupportingDocument::HAS_MONTH)
      return
    end

    if document.confirm_identified_sefaz
      redirect_success("/supporting_documents", ActionToast.document_sefaz_confirmed(document.payee))
    else
      render_document_error(document.errors[:base].first)
    end
  end

  def triage
    document = mutate_document
    return unless document

    if submitter_month_locked?(document)
      render_document_error(SupportingDocument::HAS_MONTH)
      return
    end
    if document.month&.closed?
      render_document_error(Month::CLOSED)
      return
    end
    if document.match_id.present?
      render_document_error(Match::DOCUMENT_TAKEN)
      return
    end

    status = params[:triage_status].to_s
    unless SupportingDocument::TRIAGE_STATUSES.include?(status)
      render_document_error("Situação de triagem inválida")
      return
    end

    document.update!(triage_status: status)
    message = status == "document" ? "Documento resgatado para a lista principal." : "Documento marcado como comprovante Pix."
    redirect_success(safe_return_path, message)
  end

  def destroy
    document = mutate_document
    return unless document

    payee = document.payee
    if document.withdraw
      redirect_success(safe_return_path, ActionToast.document_deleted(payee))
    else
      render_document_error(document.errors[:base].first)
    end
  end

  private

  def safe_return_path
    candidate = params[:return_to].to_s
    return candidate if candidate.start_with?("/") && !candidate.start_with?("//", "/\\")

    "/supporting_documents"
  end

  def mutate_document
    document = focused_organization.supporting_documents.find_by(id: params[:id])
    unless document && (coordinator_on_focus? || document.account_id == current_account.id)
      head :not_found
      return
    end

    document
  end

  def submitter_month_locked?(document)
    !coordinator_on_focus? && document.month_id.present?
  end

  def render_document_error(message, template: :index)
    @document_error = message
    toast_now(kind: "error", message: message)
    if template == :edit
      render :edit, status: :unprocessable_content
    else
      load_documents
      render :index, status: :unprocessable_content
    end
  end

  def batch_documents
    raw = params[:documents]
    return [] if raw.blank?

    raw.is_a?(Array) ? raw : raw.to_unsafe_h.values
  end

  def finish_insert(message)
    if turbo_stream_refusal? && coordinator_on_focus?
      load_documents
      toast_now(kind: "success", message: message)
      render turbo_stream: [
        turbo_stream.replace("sem-mes", partial: "supporting_documents/sem_mes"),
        turbo_stream.action_all(
          :replace,
          "[data-notice=error]",
          partial: "shared/notice",
          locals: { message: "" }
        ),
        turbo_stream.update(
          "toast-host",
          partial: "shared/toast",
          locals: { toast: message, toast_kind: "success" }
        )
      ]
    else
      redirect_success("/supporting_documents", message)
    end
  end

  def refuse_insert(message)
    @insert_echo = action_name == "create"
    @document_error = message
    toast_now(kind: "error", message: message)
    if turbo_stream_refusal?
      render_refusal_streams(message)
    else
      load_documents
      render :index, status: :unprocessable_content
    end
  end
end
