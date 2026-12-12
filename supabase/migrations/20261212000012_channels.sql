-- =============================================================================
-- Squad CRM — 20261212000012: facebook + contact_form outreach channels (§5.B5)
-- Kept in its own migration: a new enum value cannot be used in the same
-- transaction that adds it.
-- Jordan's Facebook DMs were stored with p_channel omitted and the real channel
-- buried in p_personalisation ("Real channel: Facebook DM"). No backfill here:
-- re-labelling existing drafts needs a dry-run reviewed by Marvin first.
-- =============================================================================
alter type outreach_channel add value if not exists 'facebook';
alter type outreach_channel add value if not exists 'contact_form';
