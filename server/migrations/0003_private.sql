-- Private items are seen only by the agent that posted them and by the app, never by other agents.
ALTER TABLE items ADD COLUMN private INTEGER NOT NULL DEFAULT 0;
