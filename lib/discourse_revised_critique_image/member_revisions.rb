# frozen_string_literal: true

module DiscourseRevisedCritiqueImage
  # What a member's revisions leave on topics: notes, captions and file names, in
  # the topic's custom fields. The topic page keeps giving the latest note to
  # every reader, so these have to go when the member's account is deleted.
  #
  # The topic can belong to someone else by then. NPN's staff give an emptied
  # first post to an account of their own, so that the critiques under it stay.
  # So this goes by who wrote each revision, and not by who owns the topic.
  # Revisions by anyone else on the same topic stay.
  #
  # It works on the rows themselves. Saving them through the topic would check and
  # rewrite all its fields, also those of other plugins, and one that is wrong
  # would stop the account's deletion.
  #
  # Posts are never touched: a critique can't be lost here.
  module MemberRevisions
    # The lists in which each entry has a `user_id`.
    AUTHORED_LISTS = [
      REVISED_IMAGE_HISTORY,
      PROJECT_REVISIONS_KEY,
      NpnMetadata::REVISION_IMAGES,
    ].freeze

    module_function

    def delete_all(user_id)
      fields_by(user_id)
        .distinct
        .pluck(:topic_id)
        .each do |topic_id|
          rewrite(topic_id, RevisionHistory::FIELDS, user_id) { |lists| revision_fields(lists) }
          rewrite(topic_id, ProjectRevisionHistory::FIELDS, user_id) do |lists|
            project_fields(lists)
          end
        end
    end

    def reassign(from_id, to_id)
      fields_by(from_id).find_each do |field|
        value =
          if field.name == REVISED_IMAGE_ADDED_BY_USER_ID
            to_id.to_s
          else
            field.value.gsub(/"user_id":\s*"?#{from_id.to_i}\b"?/) { "\"user_id\":#{to_id}" }
          end
        field.update_columns(value: value)
      end
    end

    # Replaces the topic's `names` with what the block makes of the revisions that
    # are left. Does nothing when none of them is by this member.
    def rewrite(topic_id, names, user_id)
      rows = TopicCustomField.where(topic_id: topic_id, name: names)
      return if !rows.merge(fields_by(user_id)).exists?

      lists = rows.where(name: AUTHORED_LISTS).order(:id).pluck(:name, :value)
      lists =
        lists.each_with_object(Hash.new { [] }) do |(name, value), others|
          others[name] += entries_in(value).reject { |entry| entry["user_id"].to_i == user_id }
        end

      rows.delete_all
      fields = yield(lists).compact
      return if fields.empty?
      TopicCustomField.insert_all!(
        fields.map { |name, value| { topic_id: topic_id, name: name, value: value.to_s } },
      )
    end

    # A v1.2 topic has only the fields that follow the latest revision, so there
    # is nothing left of it.
    def revision_fields(lists)
      history = lists[REVISED_IMAGE_HISTORY]
      return {} if history.empty?

      latest = history.last
      images = lists[NpnMetadata::REVISION_IMAGES]
      {
        REVISED_IMAGE_HISTORY => history.to_json,
        REVISED_IMAGE_UPLOAD_ID => latest["upload_id"],
        REVISED_IMAGE_ADDED_AT => latest["updated_at"],
        REVISED_IMAGE_ADDED_BY_USER_ID => latest["user_id"],
        REVISED_IMAGE_NOTE => latest["note"],
        NpnMetadata::REVISION_COUNT => images.size,
        NpnMetadata::LATEST_REVISION_UPLOAD_ID => images.last&.dig("upload_id"),
        NpnMetadata::LATEST_REVISION_IMAGE_URL => images.last&.dig("image_url"),
        NpnMetadata::REVISION_IMAGES => images.to_json,
      }
    end

    def project_fields(lists)
      revisions = lists[PROJECT_REVISIONS_KEY]
      return {} if revisions.empty?

      {
        PROJECT_REVISIONS_KEY => revisions.to_json,
        PROJECT_REVISIONS_SCHEMA_KEY => PROJECT_REVISIONS_SCHEMA_VERSION,
      }
    end

    # Nobody can read a list that isn't JSON, so nothing is lost with it.
    def entries_in(value)
      Array.wrap(JSON.parse(value)).grep(Hash)
    rescue JSON::ParserError
      []
    end

    # In a note, the quotes would have a backslash before them.
    def fields_by(user_id)
      TopicCustomField
        .where(name: AUTHORED_LISTS)
        .where("value ~ ?", "\"user_id\":\\s*\"?#{user_id.to_i}\\M")
        .or(TopicCustomField.where(name: REVISED_IMAGE_ADDED_BY_USER_ID, value: user_id.to_s))
    end
  end
end
