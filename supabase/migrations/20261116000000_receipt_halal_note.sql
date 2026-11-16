alter table receipt_settings
  add column if not exists show_halal boolean not null default false,
  add column if not exists halal_note text not null default '100% HALAL FOOD';
