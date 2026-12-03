# frozen_string_literal: true

module LalabasePlus
  module ExternalRefs
    # The latest value of one kind for a ticket, read across the ticket itself
    # and its comments. The outbound reply needs the Message-ID of the last
    # inbound mail: an inbound mail that created a comment stores its ref on
    # that comment, one that created the ticket stores it on the ticket. Both
    # are "on that ticket" from the reader's point of view.
    module Latest
      def self.call(ticket:, kind:)
        scope = ExternalRef.where(organisation_id: ticket.organisation_id, kind: kind.to_s)
        on_ticket = scope.where(record_type: 'Ticket', record_id: ticket.id)
        on_posts = scope.where(record_type: 'Post', record_id: ticket.posts.select(:id))

        on_ticket.or(on_posts).order(created_at: :desc, id: :desc).pick(:value)
      end
    end
  end
end
