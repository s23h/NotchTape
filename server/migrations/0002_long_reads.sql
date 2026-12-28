-- 'headline' is the left of the notch, 'long' the right: one essay or paper at a time.
ALTER TABLE items ADD COLUMN slot TEXT NOT NULL DEFAULT 'headline' CHECK (slot IN ('headline', 'long'));
ALTER TABLE items ADD COLUMN site TEXT;
ALTER TABLE items ADD COLUMN minutes INTEGER;
