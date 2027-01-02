class SupportingDocument
  module ContextCaption
    CONTEXT_CAPTION_MAX = 500
    CHANNEL_WEB = "web"
    CHANNEL_WHATSAPP = "whatsapp"
    INTAKE_CHANNELS = [ CHANNEL_WEB, CHANNEL_WHATSAPP ].freeze
    INTAKE_CHANNEL_LABELS = {
      CHANNEL_WHATSAPP => "WhatsApp"
    }.freeze
    CONTEXT_CAPTION_LENGTH = "Legenda de contexto pode ter no máximo 500 caracteres"
    CONTEXT_CAPTION_LOCKED = "A legenda original enviada por outro canal não pode ser alterada"
    BAD_INTAKE_CHANNEL = "Canal de origem inválido"

    def context_caption_locked?
      (intake_channel.presence || CHANNEL_WEB) != CHANNEL_WEB
    end

    def context_caption_edit_label
      return "Legenda de contexto (opcional)" unless context_caption_locked?

      channel_name = INTAKE_CHANNEL_LABELS.fetch(intake_channel, intake_channel.to_s.capitalize)
      "Legenda original (#{channel_name})"
    end

    private

    def resolve_context_caption_and_channel(attrs)
      next_channel = if persisted?
        intake_channel
      elsif attrs.key?(:intake_channel) && attrs[:intake_channel].present?
        attrs[:intake_channel].to_s.strip
      else
        intake_channel.presence || CHANNEL_WEB
      end

      unless INTAKE_CHANNELS.include?(next_channel)
        errors.add(:base, BAD_INTAKE_CHANNEL)
        return nil
      end

      posted_caption = attrs.key?(:context_caption) ? attrs[:context_caption].to_s.strip.presence : nil
      if persisted? && context_caption_locked?
        if attrs.key?(:context_caption) && posted_caption != context_caption
          errors.add(:base, CONTEXT_CAPTION_LOCKED)
          return nil
        end

        return [ context_caption, next_channel ]
      end

      next_caption = attrs.key?(:context_caption) ? posted_caption : context_caption.to_s.strip.presence
      if next_caption && next_caption.length > CONTEXT_CAPTION_MAX
        errors.add(:base, CONTEXT_CAPTION_LENGTH)
        return nil
      end

      [ next_caption, next_channel ]
    end
  end
end
