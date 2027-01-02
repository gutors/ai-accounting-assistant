class AuxiliaryStatementsController < ApplicationController
  before_action :require_coordinator_organization

  def create
    month = find_focused_month
    return unless month

    attrs = auxiliary_params
    bank_account = resolve_bank_account(attrs[:bank_account_id])
    return if performed?

    auxiliary = AuxiliaryStatement.attach(
      month: month,
      label: attrs[:label],
      bank_account: bank_account,
      pdf: attrs[:pdf]
    )

    if auxiliary.errors.empty?
      redirect_success("/months/#{month.year_month}", ActionToast.auxiliary_statement_attached(auxiliary))
    else
      render_auxiliary_error(
        month,
        auxiliary.errors[:base].first,
        add_open: true,
        form: { label: attrs[:label].to_s, bank_account_id: attrs[:bank_account_id].presence }
      )
    end
  end

  def update
    month = find_focused_month
    return unless month

    auxiliary = month.auxiliary_statements.find_by(id: params[:id])
    unless auxiliary
      head :not_found
      return
    end

    attrs = auxiliary_params
    bank_account = if attrs.key?(:bank_account_id)
      resolve_bank_account(attrs[:bank_account_id])
    else
      :unchanged
    end
    return if performed?

    auxiliary.replace(
      pdf: attrs[:pdf],
      label: attrs.key?(:label) ? attrs[:label] : :unchanged,
      bank_account: bank_account
    )

    if auxiliary.errors.empty?
      redirect_success("/months/#{month.year_month}", ActionToast.auxiliary_statement_updated(auxiliary))
    else
      render_auxiliary_error(month, auxiliary.errors[:base].first)
    end
  end

  def destroy
    month = find_focused_month
    return unless month

    auxiliary = month.auxiliary_statements.find_by(id: params[:id])
    unless auxiliary
      head :not_found
      return
    end

    label = auxiliary.label
    auxiliary.remove_from_month

    if auxiliary.errors.empty?
      redirect_success("/months/#{month.year_month}", ActionToast.auxiliary_statement_removed(label))
    else
      render_auxiliary_error(month, auxiliary.errors[:base].first)
    end
  end

  private

  def auxiliary_params
    source = params[:auxiliary_statement].is_a?(ActionController::Parameters) ? params[:auxiliary_statement] : params
    source.permit(:label, :bank_account_id, :pdf)
  end

  def resolve_bank_account(raw_id)
    return nil if raw_id.blank?

    account = focused_organization.bank_accounts.find_by(id: raw_id, active: true)
    unless account
      head :not_found
      return nil
    end

    account
  end

  def render_auxiliary_error(month, message, add_open: false, form: nil)
    @month = month
    @auxiliary_error = message
    @auxiliary_statement_open = true
    @auxiliary_add_open = add_open
    @auxiliary_form = form if form
    load_month_page
    render "months/show", status: :unprocessable_content
  end
end
