import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import UppyImageUploader from "discourse/components/uppy-image-uploader";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { not } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DModal from "discourse/ui-kit/d-modal";
import DModalCancel from "discourse/ui-kit/d-modal-cancel";
import { i18n } from "discourse-i18n";
import {
  HOLD_MS,
  keepUnsentRevision,
  takeUnsentRevision,
  unsentRevisionKey,
} from "../../lib/unsent-revisions";

export default class RevisedImageModal extends Component {
  @service modal;
  @service router;
  @service siteSettings;

  @tracked uploadedImageUrl;
  @tracked uploadedUploadId;
  @tracked note = "";
  @tracked submitting = false;
  @tracked held = false;
  @tracked restored = false;

  // Set by Cancel and by a sent revision: nothing is left to keep.
  finished = false;

  // Fixed when the window opens: the topic can change while it's open.
  key = unsentRevisionKey(this.topic, this.mode);

  constructor() {
    super(...arguments);
    const unsent = takeUnsentRevision(this.key);
    if (unsent) {
      Object.assign(this, unsent);
      this.restored = true;
    }
  }

  willDestroy() {
    super.willDestroy(...arguments);
    // While it is being sent, submit() decides.
    if (
      !this.finished &&
      !this.submitting &&
      (this.uploadedUploadId || this.note.trim())
    ) {
      this.keepWork();
    }
  }

  keepWork() {
    const { uploadedImageUrl, uploadedUploadId, note } = this;
    keepUnsentRevision(this.key, {
      uploadedImageUrl,
      uploadedUploadId,
      note,
    });
  }

  get topic() {
    return this.args.model.topic;
  }

  // "add" or "replace_latest". Defaults to "add" for backwards compat with
  // any callers that don't supply a mode.
  get mode() {
    return this.args.model.mode === "replace_latest" ? "replace_latest" : "add";
  }

  get isReplaceMode() {
    return this.mode === "replace_latest";
  }

  get isFirstRevision() {
    return (
      !this.isReplaceMode &&
      (this.topic?.revised_critique_image_revision_count || 0) === 0
    );
  }

  get title() {
    if (this.isReplaceMode) {
      return i18n(
        "discourse_revised_critique_image.modal.title_replace_latest"
      );
    }
    if (this.isFirstRevision) {
      return i18n("discourse_revised_critique_image.modal.title_add_first");
    }
    return i18n("discourse_revised_critique_image.modal.title_add_another");
  }

  get submitLabelKey() {
    if (this.isReplaceMode) {
      return "discourse_revised_critique_image.modal.submit_replace_latest";
    }
    if (this.isFirstRevision) {
      return "discourse_revised_critique_image.modal.submit_add_first";
    }
    return "discourse_revised_critique_image.modal.submit_add_another";
  }

  get maxNoteLength() {
    return (
      parseInt(this.siteSettings.revised_critique_note_max_length, 10) || 500
    );
  }

  get noteTooLong() {
    return this.note.length > this.maxNoteLength;
  }

  get remainingChars() {
    return this.maxNoteLength - this.note.length;
  }

  get submitDisabled() {
    return this.submitting || !this.uploadedUploadId || this.noteTooLong;
  }

  @action
  onUploadDone(upload) {
    this.uploadedImageUrl = upload.url;
    this.uploadedUploadId = upload.id;
  }

  @action
  onUploadDeleted() {
    this.uploadedImageUrl = null;
    this.uploadedUploadId = null;
  }

  @action
  onNoteInput(event) {
    this.note = event.target.value;
  }

  @action
  async submit() {
    if (this.submitDisabled) {
      return;
    }

    this.submitting = true;
    this.held = true;
    const release = setTimeout(() => (this.held = false), HOLD_MS);
    try {
      await ajax(`/revised-critique-image/topics/${this.topic.id}/revisions`, {
        type: "POST",
        ignoreUnsent: false, // or a dropped connection never counts as failed
        data: {
          upload_id: this.uploadedUploadId,
          note: this.note.trim(),
          mode: this.mode,
        },
      });

      this.finished = true;
      // Someone who left this window while it was sending may have opened
      // another one since. Loading the topic again would close that one too.
      if (!this.isDestroying) {
        this.args.closeModal();
      }
      if (!this.modal.activeModal) {
        this.router.refresh();
      }
    } catch (e) {
      if (this.isDestroying) {
        this.keepWork();
      }
      popupAjaxError(e);
    } finally {
      clearTimeout(release);
      this.held = false;
      this.submitting = false;
    }
  }

  @action
  cancel() {
    this.finished = true;
    this.args.closeModal();
  }

  <template>
    <DModal
      class="revised-image-modal"
      @title={{this.title}}
      @closeModal={{@closeModal}}
      @dismissable={{not this.held}}
    >
      <:body>
        <p class="revised-image-modal__description">
          {{i18n "discourse_revised_critique_image.modal.description"}}
        </p>

        {{#if this.isReplaceMode}}
          <p class="revised-image-modal__replace-helper">
            {{i18n "discourse_revised_critique_image.modal.replace_helper"}}
          </p>
        {{/if}}

        {{#if this.restored}}
          <p class="revised-image-modal__restored">
            {{i18n "discourse_revised_critique_image.restored"}}
          </p>
        {{/if}}

        <UppyImageUploader
          @id="revised-image-uploader"
          @type="revised_critique_image"
          @imageUrl={{this.uploadedImageUrl}}
          @onUploadDone={{this.onUploadDone}}
          @onUploadDeleted={{this.onUploadDeleted}}
        />

        <div class="revised-image-modal__note">
          <label
            for="revised-image-note"
            class="revised-image-modal__note-label"
          >
            {{i18n "discourse_revised_critique_image.modal.note_label"}}
          </label>
          <p class="revised-image-modal__note-helper">
            {{i18n "discourse_revised_critique_image.modal.note_helper"}}
          </p>
          <textarea
            id="revised-image-note"
            class="revised-image-modal__note-input"
            rows="3"
            maxlength={{this.maxNoteLength}}
            placeholder={{i18n
              "discourse_revised_critique_image.modal.note_placeholder"
            }}
            value={{this.note}}
            {{on "input" this.onNoteInput}}
          ></textarea>
          <p
            class="revised-image-modal__note-counter
              {{if this.noteTooLong 'revised-image-modal__note-counter--over'}}"
          >
            {{#if this.noteTooLong}}
              {{i18n
                "discourse_revised_critique_image.errors.note_too_long"
                max=this.maxNoteLength
              }}
            {{else}}
              {{i18n
                "discourse_revised_critique_image.modal.note_counter"
                remaining=this.remainingChars
              }}
            {{/if}}
          </p>
        </div>
      </:body>

      <:footer>
        <DButton
          class="btn-primary revised-image-modal__submit"
          @action={{this.submit}}
          @disabled={{this.submitDisabled}}
          @label={{if
            this.submitting
            "discourse_revised_critique_image.modal.submitting"
            this.submitLabelKey
          }}
        />
        {{#unless this.submitting}}
          <DModalCancel @close={{this.cancel}} />
        {{/unless}}
      </:footer>
    </DModal>
  </template>
}
