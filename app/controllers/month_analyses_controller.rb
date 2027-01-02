class MonthAnalysesController < ApplicationController
  before_action :require_coordinator_organization

  def show
    month = find_month_with_visible_movements
    return unless month

    @month = month
    load_analysis_page
  end

  def create
    month = find_month_with_visible_movements
    return unless month

    analysis = MonthAnalysis.enqueue_for(month)
    if analysis.errors.any?
      @month = month
      @analysis_error = analysis.errors[:base].first
      toast_now(kind: "error", message: @analysis_error)
      load_analysis_page
      render :show, status: :unprocessable_content
      return
    end

    redirect_success("/months/#{month.year_month}/analysis", "Análise do mês iniciada.")
  end

  def confirm_ready
    month = find_month_with_visible_movements
    return unless month

    result = MonthAnalysis.confirm_ready_for(month)
    if result[:error]
      @month = month
      @analysis_error = result[:error]
      toast_now(kind: "error", message: @analysis_error)
      load_analysis_page
      render :show, status: :unprocessable_content
      return
    end

    total = result[:matches] + result[:exceptions]
    message = if total.zero?
      "Nenhum item pronto pendente para confirmar."
    else
      "#{result[:matches]} casamento(s) e #{result[:exceptions]} exceção(ões) confirmados."
    end
    redirect_success("/months/#{month.year_month}/analysis", message)
  end

  def confirm_item
    month = find_month_with_visible_movements
    return unless month

    result = MonthAnalysis.confirm_item_for(
      month,
      item_kind: params[:item_kind],
      payment_ids: params[:payment_ids],
      supporting_document_ids: params[:supporting_document_ids],
      observation: params[:observation],
      exception_kind: params[:exception_kind],
      extra_exception_kind_id: params[:extra_exception_kind_id]
    )
    if result[:ok]
      message = result[:kind] == "match" ? "Casamento confirmado." : "Exceção marcada."
      redirect_success("/months/#{month.year_month}/analysis", message)
    else
      @month = month
      @analysis_error = result[:error]
      toast_now(kind: "error", message: @analysis_error)
      load_analysis_page
      render :show, status: :unprocessable_content
    end
  end

  private

  def load_analysis_page
    @analysis = @month.month_analysis
    @blocks = MonthAnalysis::ReviewBlocks.new(@month).call
  end
end
