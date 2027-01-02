# frozen_string_literal: true

describe DiscourseRevisedCritiqueImage::MemberRevisions do
  fab!(:admin)
  fab!(:npn, :admin)
  fab!(:leaving) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:staying) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:topic) { Fabricate(:topic, user: leaving, title: "Frost on the reeds at dawn") }
  fab!(:first_post) do
    Fabricate(:post, topic: topic, user: leaving, raw: "My photograph of reeds.")
  end
  fab!(:critique) do
    Fabricate(:post, topic: topic, user: staying, raw: "I would crop a little from the left.")
  end
  fab!(:others_topic) { Fabricate(:topic, user: staying, title: "Fog over the salt marsh") }

  let(:revision_fields) do
    DiscourseRevisedCritiqueImage::RevisionHistory::FIELDS +
      DiscourseRevisedCritiqueImage::ProjectRevisionHistory::FIELDS
  end

  def revise(topic, user, note)
    upload = Fabricate(:upload, user: user, original_filename: "#{user.username}.jpg")
    DiscourseRevisedCritiqueImage::RevisionHistory.for(topic.reload).add!(
      upload: upload,
      user: user,
      note: note,
    )
  end

  def revise_project(topic, user, note)
    image = { "id" => "slot-1", "upload_id" => 1, "caption" => "Caption by #{user.username}" }
    DiscourseRevisedCritiqueImage::ProjectRevisionHistory.for(topic.reload).add!(
      images: [image],
      user: user,
      note: note,
    )
  end

  def stored(topic)
    TopicCustomField.where(topic_id: topic.id, name: revision_fields).pluck(:name, :value).sort
  end

  # What NPN's staff do first, so that the critiques stay: give the emptied first
  # post to an account of NPN's own.
  def hand_over(topic)
    PostOwnerChanger.new(
      post_ids: [topic.first_post.id],
      topic_id: topic.id,
      new_owner: npn,
      acting_user: admin,
    ).change_owner!
  end

  def delete_account(user, **opts)
    UserDestroyer.new(admin).destroy(user.reload, context: "asked for it", **opts)
  end

  def note_for_readers(topic)
    view = TopicView.new(topic.id, staying)
    TopicViewSerializer.new(view, scope: Guardian.new(staying), root: false).as_json[
      :revised_critique_image
    ]
  end

  before { enable_current_plugin }

  it "takes the notes, file names and captions of a deleted account, and nobody else's" do
    revise(topic, leaving, "First note")
    revise(topic, leaving, "Second note")
    revise_project(topic, leaving, "Project note")
    revise(others_topic, staying, "A note that stays")
    revise_project(others_topic, staying, "A project note that stays")
    others = stored(others_topic)
    hand_over(topic)
    expect(note_for_readers(topic)[:note]).to eq("Second note")

    expect(delete_account(leaving)).to be_destroyed

    expect(stored(topic)).to be_empty
    expect(note_for_readers(topic)).to be_nil
    expect(stored(others_topic)).to eq(others)
    expect(note_for_readers(others_topic)[:note]).to eq("A note that stays")
    expect(critique.reload).to have_attributes(
      raw: "I would crop a little from the left.",
      user_id: staying.id,
      deleted_at: nil,
    )
    expect(topic.reload.deleted_at).to be_nil
  end

  it "keeps the revision of whoever got the topic afterwards" do
    revise(topic, leaving, "Note by the member who left")
    revise_project(topic, leaving, "Project note by the member who left")
    PostOwnerChanger.new(
      post_ids: [first_post.id],
      topic_id: topic.id,
      new_owner: staying,
      acting_user: admin,
    ).change_owner!
    revise(topic, staying, "Note by the new owner")
    revise_project(topic, staying, "Project note by the new owner")
    theirs =
      [
        DiscourseRevisedCritiqueImage::REVISED_IMAGE_HISTORY,
        DiscourseRevisedCritiqueImage::NpnMetadata::REVISION_IMAGES,
        DiscourseRevisedCritiqueImage::PROJECT_REVISIONS_KEY,
      ].to_h { |name| [name, topic.reload.custom_fields[name].last] }
    # Another plugin's field that can't be read: it has to come through as it is.
    TopicCustomField.create!(
      topic_id: topic.id,
      name: "npn_project_submission_data",
      value: "{broken",
    )
    other_fields = TopicCustomField.where(topic_id: topic.id).where.not(name: revision_fields)
    others = other_fields.order(:id).map(&:attributes)

    delete_account(leaving)

    theirs.each { |name, entry| expect(Topic.find(topic.id).custom_fields[name]).to eq([entry]) }
    expect(Topic.find(topic.id).custom_fields).to include(
      DiscourseRevisedCritiqueImage::REVISED_IMAGE_ADDED_BY_USER_ID => staying.id,
      DiscourseRevisedCritiqueImage::REVISED_IMAGE_NOTE => "Note by the new owner",
      DiscourseRevisedCritiqueImage::NpnMetadata::REVISION_COUNT => 1,
    )
    expect(other_fields.order(:id).map(&:attributes)).to eq(others)

    history = DiscourseRevisedCritiqueImage::RevisionHistory.for(Topic.find(topic.id))
    expect(history.entries.map { |e| e["note"] }).to eq(["Note by the new owner"])
    projects = DiscourseRevisedCritiqueImage::ProjectRevisionHistory.for(Topic.find(topic.id))
    expect(projects.entries.map { |e| e["note"] }).to eq(["Project note by the new owner"])
    expect(stored(topic).to_s).not_to include("the member who left", leaving.username)
    expect(note_for_readers(topic)[:note]).to eq("Note by the new owner")
  end

  it "goes back to the revision before when the latest was by the one who left" do
    revise(topic, staying, "An earlier note by someone else")
    before = stored(topic)
    revise(topic, leaving, "A later note")
    hand_over(topic)

    delete_account(leaving)

    expect(stored(topic)).to eq(before)
  end

  it "takes a revision that was saved twice at the same moment" do
    revise(topic, leaving, "A note")
    revise_project(topic, leaving, "A project note")
    TopicCustomField
      .where(topic_id: topic.id, name: revision_fields)
      .pluck(:name, :value)
      .each { |name, value| TopicCustomField.create!(topic_id: topic.id, name:, value:) }
    hand_over(topic)

    delete_account(leaving)

    expect(stored(topic)).to be_empty
  end

  it "takes the note of a v1.2 topic, also when its file is gone" do
    topic.custom_fields[DiscourseRevisedCritiqueImage::REVISED_IMAGE_UPLOAD_ID] = -99
    topic.custom_fields[DiscourseRevisedCritiqueImage::REVISED_IMAGE_ADDED_BY_USER_ID] = leaving.id
    topic.custom_fields[DiscourseRevisedCritiqueImage::REVISED_IMAGE_NOTE] = "An old note"
    topic.save_custom_fields(true)
    hand_over(topic)

    expect { delete_account(leaving) }.to change { stored(topic).size }.from(3).to(0)
  end

  it "takes them from a topic that was deleted with the account" do
    critique.destroy!
    revise(topic, leaving, "A note")

    delete_account(leaving, delete_posts: true)

    expect(Topic.with_deleted.find(topic.id).deleted_at).to be_present
    expect(stored(topic)).to be_empty
  end

  it "doesn't confuse members whose numbers start the same, or a note that looks like a field" do
    near = Fabricate(:user, id: leaving.id * 10 + 1)
    revise(others_topic, near, %(See "user_id":#{leaving.id}, and mind the edge))
    before = stored(others_topic)
    hand_over(topic)

    delete_account(leaving)

    expect(stored(others_topic)).to eq(before)
  end

  it "leaves the topic's other fields alone" do
    topic.upsert_custom_fields("npn_submission_type" => "image_critique")
    revise(topic, leaving, "A note")
    hand_over(topic)

    delete_account(leaving)

    expect(Topic.find(topic.id).custom_fields).to include("npn_submission_type" => "image_critique")
  end

  it "works while the plugin is turned off" do
    revise(topic, leaving, "A note")
    hand_over(topic)
    SiteSetting.revised_critique_enabled = false

    delete_account(leaving)

    expect(stored(topic)).to be_empty
  end

  it "keeps everything when the deletion fails after all" do
    revise(topic, leaving, "A note")
    hand_over(topic)
    before = stored(topic)
    allow(StaffActionLogger).to receive(:new).and_raise("the log is broken")

    expect { delete_account(leaving) }.to raise_error("the log is broken")
    expect(User.exists?(leaving.id)).to eq(true)
    expect(stored(topic)).to eq(before)
  end

  it "merges nobody else's revisions, also while the plugin is turned off" do
    near = Fabricate(:user, id: leaving.id * 10 + 1)
    revise(others_topic, near, %(See "user_id":#{leaving.id}, and mind the edge))
    revise(topic, leaving, "A note")
    before = stored(others_topic)
    SiteSetting.revised_critique_enabled = false

    UserMerger.new(leaving, staying, admin).merge!

    expect(stored(others_topic)).to eq(before)
    expect(
      Topic.find(topic.id).custom_fields[DiscourseRevisedCritiqueImage::REVISED_IMAGE_HISTORY],
    ).to contain_exactly(a_hash_including("user_id" => staying.id, "note" => "A note"))
  end

  it "keeps the revisions when two accounts are merged, and takes them with the second" do
    revise(topic, leaving, "First note")
    revise(topic, leaving, "Second note")
    revise_project(topic, leaving, "Project note")

    UserMerger.new(leaving, staying, admin).merge!

    expect(User.exists?(leaving.id)).to eq(false)
    history = DiscourseRevisedCritiqueImage::RevisionHistory.for(Topic.find(topic.id))
    expect(history.entries.map { |e| e["note"] }).to eq(["First note", "Second note"])
    expect(note_for_readers(topic)).to include(note: "Second note", added_by_user_id: staying.id)

    described_class.delete_all(staying.id)
    expect(stored(topic)).to be_empty
  end
end
