-- =============================================================================
-- Migration 010: Reminder note type
-- =============================================================================
-- Reminders were saved as appointments. This gives them a type of their own;
-- "Appointment" stays for visits. Reminders already there keep the type they
-- have.
--
-- Until this has run, the app saves a Reminder as an Appointment. An older
-- version of the app shows a Reminder as a plain "Note" and saves it back
-- with the same type.
--
-- color_hex is the light value of the iOS `Color.DS.reminder`. The slug is
-- `NoteType.reminder.rawValue`.
--
-- Only adds a row. Re-runnable.
-- =============================================================================

insert into public.note_types (slug, display_name, color_hex, icon, structured_data_schema)
values ('reminder', 'Reminder', '#5F6FB0', 'bell.fill', '{"fields": []}'::jsonb)
on conflict do nothing;
