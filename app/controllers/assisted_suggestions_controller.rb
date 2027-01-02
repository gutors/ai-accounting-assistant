class AssistedSuggestionsController < ApplicationController
  before_action :require_coordinator_organization

  def create
    month = find_month_with_visible_movements
    return unless month

    if month.closed?
      render_after_month_mutate(month, Month::CLOSED)
      return
    end

    outcome = AssistedSuggestion.refresh_for(month)
    redirect_with_toast(
      matches_redirect_path(month),
      kind: toast_kind_for(outcome),
      message: toast_message_for(outcome)
    )
  end

  private

  def matches_redirect_path(month)
    account_id = params[:bank_account_id].presence
    if account_id
      "/months/#{month.year_month}/matches?bank_account_id=#{ERB::Util.url_encode(account_id)}"
    else
      "/months/#{month.year_month}/matches"
    end
  end

  def toast_kind_for(outcome)
    outcome.status == :unavailable ? "error" : "success"
  end

  def toast_message_for(outcome)
    case outcome.status
    when :unavailable
      "Sugestões adicionais indisponíveis no momento. Seguindo com o fluxo manual."
    when :nothing_pending
      "Nenhum pagamento pendente adicional para sugerir."
    else
      total = outcome.match_count + outcome.exception_count
      if total.zero?
        "Nenhuma sugestão adicional encontrada."
      else
        match_word = outcome.match_count == 1 ? "sugestão de casamento" : "sugestões de casamento"
        exc_word = outcome.exception_count == 1 ? "de exceção" : "de exceção"
        "#{outcome.match_count} #{match_word} e #{outcome.exception_count} #{exc_word} atualizadas."
      end
    end
  end
end
