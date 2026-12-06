-- A ZCode session store with invented rows, shaped like `~/.zcode/cli/db/db.sqlite` (ZCode 4.1.2).
-- No real session, path or text: the names here are made up for Tests/CoreChecks/GLMChecks.swift.
-- `__HOME__` is replaced by the test's temporary home; `__NOW__` by the test's clock, in milliseconds.
-- Every time below is so many milliseconds before __NOW__.
--
-- Sessions and what they should read as:
--   s-working      a Bash call is running                         → working, "Bash · swift build"
--   s-permission   ZCode asked about a Bash call ten seconds ago   → waiting, "Bash · rm -rf dist build"
--   s-fresh        a Bash call was scheduled half a second ago     → working: nobody was asked
--                     (waiting only in a store without `tool_usage`, after two seconds)
--   s-question     AskUserQuestion is running                     → waiting, "question: …"
--   s-streaming    the answer is being written, no tool is live    → working
--   s-newprompt    a new prompt after a finished run               → working
--   s-done         last run completed                              → done
--   s-interrupted  last run was stopped                            → done, interrupted
--   s-error        last run failed                                 → done, interrupted
--   s-light        a flash model finished                          → done, light model
--   sess_subagent_agent_1111…  works under s-parent                → subagent, title from metadata.json
--   sess_subagent_agent_2222…  works under s-coldparent            → subagent; its parent is older than the window
--   s-draft        a draft in ZCode's own workspace                → no project
--   s-deleted, s-archived, s-old                                  → not listed

CREATE TABLE session (
  id text primary key,
  project_id text not null,
  parent_id text,
  directory text not null,
  title text not null default '',
  time_created integer not null,
  time_updated integer not null,
  time_archived integer,
  time_deleted integer,
  last_outcome text,
  task_type text not null default 'interactive'
);

CREATE TABLE message (
  id text primary key,
  session_id text not null references session(id) on delete cascade,
  time_created integer not null,
  time_updated integer not null,
  data text not null
);

CREATE TABLE part (
  id text primary key,
  message_id text not null references message(id) on delete cascade,
  session_id text not null,
  time_created integer not null,
  time_updated integer not null,
  data text not null
);

CREATE TABLE session_entry (
  id text primary key,
  session_id text not null references session(id) on delete cascade,
  type text not null,
  time_created integer not null,
  time_updated integer not null,
  data text not null
);

-- One row per tool call. `approval_status` is `none` until ZCode asks the person, `requested` from then until they
-- answer, and `allowed` or `denied` after.
CREATE TABLE tool_usage (
  id text primary key,
  session_id text not null references session(id) on delete cascade,
  tool_call_id text not null,
  tool_name text not null,
  approval_status text,
  status text not null check(status in ('running', 'completed', 'error', 'cancelled')),
  started_at integer not null,
  first_output_at integer,
  completed_at integer
);

CREATE INDEX message_session_time_created_id_idx on message(session_id, time_created, id);
CREATE INDEX part_session_idx on part(session_id);
CREATE INDEX session_entry_session_type_idx on session_entry(session_id, type);
CREATE INDEX session_parent_idx on session(parent_id);
CREATE UNIQUE INDEX tool_usage_session_tool_call_idx on tool_usage(session_id, tool_call_id);

INSERT INTO session (id, project_id, parent_id, directory, title, time_created, time_updated, last_outcome) VALUES
  ('s-working',    'p1', NULL,                        '/work/alpha', 'Add GLM support',  __NOW__ - 600000, __NOW__ - 5000,  NULL),
  ('s-permission', 'p1', NULL,                        '/work/beta',  '',                __NOW__ - 300000, __NOW__ - 10000, NULL),
  ('s-fresh',      'p1', NULL,                        '/work/beta',  'Fresh tool',      __NOW__ - 20000,  __NOW__ - 500,   NULL),
  ('s-question',   'p1', NULL,                        '/work/beta',  'Pick a design',   __NOW__ - 60000,  __NOW__ - 30000, NULL),
  ('s-streaming',  'p1', NULL,                        '/work/alpha', 'Long answer',     __NOW__ - 120000, __NOW__ - 40000, NULL),
  ('s-newprompt',  'p1', NULL,                        '/work/alpha', 'Second run',      __NOW__ - 900000, __NOW__ - 2000,  'completed'),
  ('s-done',       'p1', NULL,                        '/work/alpha', 'Done work',       __NOW__ - 900000, __NOW__ - 300000, 'completed'),
  ('s-interrupted','p1', NULL,                        '/work/beta',  'Stopped run',     __NOW__ - 400000, __NOW__ - 200000, 'interrupted'),
  ('s-error',      'p1', NULL,                        '/work/beta',  'Failed run',      __NOW__ - 400000, __NOW__ - 210000, 'error'),
  ('s-light',      'p1', NULL,                        '/work/alpha', 'Light model',     __NOW__ - 80000,  __NOW__ - 60000, 'completed'),
  ('s-parent',     'p1', NULL,                        '/work/gamma', 'Refactor the reader', __NOW__ - 400000, __NOW__ - 250000, 'completed'),
  ('s-coldparent', 'p1', NULL,                        '/work/delta', 'Cold parent',     __NOW__ - 9000000, __NOW__ - 7200000, 'completed'),
  ('s-draft',      'p1', NULL,                        '__HOME__/.zcode/workspace/drafts/abc', 'A draft', __NOW__ - 50000, __NOW__ - 45000, 'completed'),
  ('s-deleted',    'p1', NULL,                        '/work/beta',  'Deleted',         __NOW__ - 100000, __NOW__ - 1000,  NULL),
  ('s-archived',   'p1', NULL,                        '/work/beta',  'Archived',        __NOW__ - 100000, __NOW__ - 1000,  NULL),
  ('s-old',        'p1', NULL,                        '/work/beta',  'Old',             __NOW__ - 9000000, __NOW__ - 7200000, NULL),
  ('sess_subagent_agent_11111111-1111-4111-8111-111111111111', 'p1', 's-parent',     '/work/gamma', '', __NOW__ - 300000, __NOW__ - 4000, NULL),
  ('sess_subagent_agent_22222222-2222-4222-8222-222222222222', 'p1', 's-coldparent', '/work/delta', '', __NOW__ - 20000,  __NOW__ - 3000, NULL),
  ('sess_subagent_agent_33333333-3333-4333-8333-333333333333', 'p1', 's-parent',     '/work/gamma', '', __NOW__ - 300000, __NOW__ - 5000, NULL),
  ('sess_subagent_agent_44444444-4444-4444-8444-444444444444', 'p1', 's-parent',     '/work/gamma', '', __NOW__ - 300000, __NOW__ - 6000, NULL),
  ('sess_subagent_agent_55555555-5555-4555-8555-555555555555', 'p1', 's-parent',     '/work/gamma', '', __NOW__ - 300000, __NOW__ - 7000, NULL);

UPDATE session SET time_deleted = __NOW__ - 500 WHERE id = 's-deleted';
UPDATE session SET time_archived = __NOW__ - 500 WHERE id = 's-archived';

-- s-working: prompt, a closed answer with a finished Read, then an open answer with a Bash call running.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-working-prompt', 's-working', __NOW__ - 600000, __NOW__ - 600000,
   '{"role":"user","time":{"created":__NOW__ - 600000},"modelSelection":{"providerId":"glm","modelId":"GLM-5.4","options":{"reasoningLevel":"high"}},"semantics":{"kind":"user_prompt"}}'),
  ('m-working-a1', 's-working', __NOW__ - 590000, __NOW__ - 580000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 590000,"completed":__NOW__ - 580000}}'),
  ('m-working-a2', 's-working', __NOW__ - 100000, __NOW__ - 5000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 100000}}');
INSERT INTO part (id, message_id, session_id, time_created, time_updated, data) VALUES
  ('p-working-text', 'm-working-prompt', 's-working', __NOW__ - 600000, __NOW__ - 600000,
   '{"type":"text","text":"add glm support to the notch","time":{"start":__NOW__ - 600000,"end":__NOW__ - 600000}}'),
  ('p-working-read', 'm-working-a1', 's-working', __NOW__ - 590000, __NOW__ - 580000,
   '{"type":"tool","callID":"call_1","tool":"Read","state":{"status":"completed","input":{"file_path":"/work/alpha/Package.swift"},"time":{"start":__NOW__ - 590000,"end":__NOW__ - 580000}}}'),
  ('p-working-bash', 'm-working-a2', 's-working', __NOW__ - 8000, __NOW__ - 5000,
   '{"type":"tool","callID":"call_2","tool":"Bash","state":{"status":"running","input":{"command":"swift build","description":"Build"},"time":{"start":__NOW__ - 8000}}}');
INSERT INTO session_entry (id, session_id, type, time_created, time_updated, data) VALUES
  ('e-working-model', 's-working', 'runtime/model_selection', __NOW__ - 600000, __NOW__ - 600000,
   '{"modelSelection":{"providerId":"glm","modelId":"GLM-5.4","options":{"reasoningLevel":"high"}}}');

-- s-permission: no title, so the first prompt names it. Ten seconds ago ZCode asked about the first Bash call, which is
-- `running` already and marked in `tool_usage`; a second one is queued behind it, newer, and is not what the person is
-- asked about.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-permission-prompt', 's-permission', __NOW__ - 300000, __NOW__ - 300000,
   '{"role":"user","time":{"created":__NOW__ - 300000},"semantics":{"kind":"user_prompt"}}'),
  ('m-permission-a1', 's-permission', __NOW__ - 290000, __NOW__ - 200000,
   '{"role":"assistant","modelId":"GLM-5.4-air","providerId":"glm","time":{"created":__NOW__ - 290000,"completed":__NOW__ - 200000}}'),
  ('m-permission-a2', 's-permission', __NOW__ - 150000, __NOW__ - 10000,
   '{"role":"assistant","modelId":"GLM-5.4-air","providerId":"glm","time":{"created":__NOW__ - 150000}}');
-- Reminders arrive as `user` rows too; only `user_prompt` is the person.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-permission-reminder', 's-permission', __NOW__ - 280000, __NOW__ - 280000,
   '{"role":"user","time":{"created":__NOW__ - 280000},"synthetic":true,"semantics":{"kind":"system_reminder"}}');
INSERT INTO part (id, message_id, session_id, time_created, time_updated, data) VALUES
  ('p-permission-text', 'm-permission-prompt', 's-permission', __NOW__ - 300000, __NOW__ - 300000,
   '{"type":"text","text":"check the build","time":{"start":__NOW__ - 300000,"end":__NOW__ - 300000}}'),
  ('p-permission-bash', 'm-permission-a2', 's-permission', __NOW__ - 10000, __NOW__ - 10000,
   '{"type":"tool","callID":"call_3","tool":"Bash","state":{"status":"running","input":{"command":"rm -rf dist build"},"time":{"start":__NOW__ - 10000}}}'),
  ('p-permission-queued', 'm-permission-a2', 's-permission', __NOW__ - 9000, __NOW__ - 9000,
   '{"type":"tool","callID":"call_3b","tool":"Bash","state":{"status":"pending","input":{"command":"npm run build"}}}');
INSERT INTO tool_usage (id, session_id, tool_call_id, tool_name, approval_status, status, started_at) VALUES
  ('u-permission-bash',   's-permission', 'call_3',  'Bash', 'requested', 'running', __NOW__ - 10000),
  ('u-permission-queued', 's-permission', 'call_3b', 'Bash', 'none',      'running', __NOW__ - 9000);

-- s-fresh: scheduled half a second ago, and nobody was asked about it.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-fresh-prompt', 's-fresh', __NOW__ - 20000, __NOW__ - 20000,
   '{"role":"user","time":{"created":__NOW__ - 20000},"semantics":{"kind":"user_prompt"}}'),
  ('m-fresh-a1', 's-fresh', __NOW__ - 15000, __NOW__ - 500,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 15000}}');
INSERT INTO part (id, message_id, session_id, time_created, time_updated, data) VALUES
  ('p-fresh-bash', 'm-fresh-a1', 's-fresh', __NOW__ - 500, __NOW__ - 500,
   '{"type":"tool","callID":"call_4","tool":"Bash","state":{"status":"pending","input":{"command":"ls -la"}}}');
INSERT INTO tool_usage (id, session_id, tool_call_id, tool_name, approval_status, status, started_at) VALUES
  ('u-fresh-bash', 's-fresh', 'call_4', 'Bash', 'none', 'running', __NOW__ - 500);

-- s-question: a question the person answers in ZCode's own window.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-question-prompt', 's-question', __NOW__ - 60000, __NOW__ - 60000,
   '{"role":"user","time":{"created":__NOW__ - 60000},"semantics":{"kind":"user_prompt"}}'),
  ('m-question-a1', 's-question', __NOW__ - 50000, __NOW__ - 30000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 50000}}');
INSERT INTO part (id, message_id, session_id, time_created, time_updated, data) VALUES
  ('p-question-ask', 'm-question-a1', 's-question', __NOW__ - 30000, __NOW__ - 30000,
   '{"type":"tool","callID":"call_5","tool":"AskUserQuestion","state":{"status":"running","input":{"questions":[{"question":"Which approach?","header":"Approach","multiSelect":false,"options":[{"label":"A","description":"first"},{"label":"B","description":"second"}]}]},"time":{"start":__NOW__ - 30000}}}');

-- s-streaming: a finished Write, then an open answer with nothing live.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-streaming-prompt', 's-streaming', __NOW__ - 120000, __NOW__ - 120000,
   '{"role":"user","time":{"created":__NOW__ - 120000},"semantics":{"kind":"user_prompt"}}'),
  ('m-streaming-a1', 's-streaming', __NOW__ - 110000, __NOW__ - 100000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 110000,"completed":__NOW__ - 100000}}'),
  ('m-streaming-a2', 's-streaming', __NOW__ - 40000, __NOW__ - 40000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 40000}}');
INSERT INTO part (id, message_id, session_id, time_created, time_updated, data) VALUES
  ('p-streaming-write', 'm-streaming-a1', 's-streaming', __NOW__ - 105000, __NOW__ - 100000,
   '{"type":"tool","callID":"call_6","tool":"Write","state":{"status":"completed","input":{"file_path":"/work/alpha/Notes.md","content":"notes"},"time":{"start":__NOW__ - 105000,"end":__NOW__ - 100000}}}');

-- s-newprompt: the first run completed; a second prompt arrived two seconds ago and has no answer row yet.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-newprompt-first', 's-newprompt', __NOW__ - 900000, __NOW__ - 900000,
   '{"role":"user","time":{"created":__NOW__ - 900000},"semantics":{"kind":"user_prompt"}}'),
  ('m-newprompt-a1', 's-newprompt', __NOW__ - 600000, __NOW__ - 590000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 600000,"completed":__NOW__ - 590000}}'),
  ('m-newprompt-second', 's-newprompt', __NOW__ - 2000, __NOW__ - 2000,
   '{"role":"user","time":{"created":__NOW__ - 2000},"semantics":{"kind":"user_prompt"}}');

-- s-done: everything closed. The part is newer than the answer, which tells a re-read from a reused log.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-done-prompt', 's-done', __NOW__ - 900000, __NOW__ - 900000,
   '{"role":"user","time":{"created":__NOW__ - 900000},"semantics":{"kind":"user_prompt"}}'),
  ('m-done-a1', 's-done', __NOW__ - 310000, __NOW__ - 305000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 310000,"completed":__NOW__ - 305000}}');
INSERT INTO part (id, message_id, session_id, time_created, time_updated, data) VALUES
  ('p-done-bash', 'm-done-a1', 's-done', __NOW__ - 301000, __NOW__ - 300000,
   '{"type":"tool","callID":"call_7","tool":"Bash","state":{"status":"completed","input":{"command":"swift test"},"output":"ok","time":{"start":__NOW__ - 301000,"end":__NOW__ - 300000}}}');

-- s-interrupted and s-error: ZCode closes the rows when a run ends, with the status `error`.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-interrupted-prompt', 's-interrupted', __NOW__ - 400000, __NOW__ - 400000,
   '{"role":"user","time":{"created":__NOW__ - 400000},"semantics":{"kind":"user_prompt"}}'),
  ('m-interrupted-a1', 's-interrupted', __NOW__ - 250000, __NOW__ - 200000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 250000,"completed":__NOW__ - 200000}}'),
  ('m-error-prompt', 's-error', __NOW__ - 400000, __NOW__ - 400000,
   '{"role":"user","time":{"created":__NOW__ - 400000},"semantics":{"kind":"user_prompt"}}'),
  ('m-error-a1', 's-error', __NOW__ - 250000, __NOW__ - 210000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 250000,"completed":__NOW__ - 210000}}');
INSERT INTO part (id, message_id, session_id, time_created, time_updated, data) VALUES
  ('p-interrupted-bash', 'm-interrupted-a1', 's-interrupted', __NOW__ - 240000, __NOW__ - 200000,
   '{"type":"tool","callID":"call_8","tool":"Bash","state":{"status":"error","input":{"command":"sleep 100"},"error":"aborted","time":{"start":__NOW__ - 240000,"end":__NOW__ - 200000}}}'),
  ('p-error-bash', 'm-error-a1', 's-error', __NOW__ - 240000, __NOW__ - 210000,
   '{"type":"tool","callID":"call_9","tool":"Bash","state":{"status":"error","input":{"command":"exit 1"},"error":"exit code 1","time":{"start":__NOW__ - 240000,"end":__NOW__ - 210000}}}');

-- s-light: a flash model.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-light-prompt', 's-light', __NOW__ - 80000, __NOW__ - 80000,
   '{"role":"user","time":{"created":__NOW__ - 80000},"semantics":{"kind":"user_prompt"}}'),
  ('m-light-a1', 's-light', __NOW__ - 70000, __NOW__ - 60000,
   '{"role":"assistant","modelId":"glm-4.5-flash","providerId":"glm","time":{"created":__NOW__ - 70000,"completed":__NOW__ - 60000}}');

-- Subagents: no prompt of their own, an open answer and a running tool.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-sub1-a1', 'sess_subagent_agent_11111111-1111-4111-8111-111111111111', __NOW__ - 5000, __NOW__ - 4000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 5000}}'),
  ('m-sub2-a1', 'sess_subagent_agent_22222222-2222-4222-8222-222222222222', __NOW__ - 4000, __NOW__ - 3000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 4000}}'),
  ('m-sub3-a1', 'sess_subagent_agent_33333333-3333-4333-8333-333333333333', __NOW__ - 6000, __NOW__ - 5000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 6000}}'),
  ('m-sub4-a1', 'sess_subagent_agent_44444444-4444-4444-8444-444444444444', __NOW__ - 7000, __NOW__ - 6000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 7000}}'),
  ('m-sub5-a1', 'sess_subagent_agent_55555555-5555-4555-8555-555555555555', __NOW__ - 8000, __NOW__ - 7000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 8000}}');
INSERT INTO part (id, message_id, session_id, time_created, time_updated, data) VALUES
  ('p-sub1-read', 'm-sub1-a1', 'sess_subagent_agent_11111111-1111-4111-8111-111111111111', __NOW__ - 5000, __NOW__ - 4000,
   '{"type":"tool","callID":"call_10","tool":"Read","state":{"status":"running","input":{"file_path":"/work/gamma/Reader.swift"},"time":{"start":__NOW__ - 5000}}}'),
  ('p-sub2-grep', 'm-sub2-a1', 'sess_subagent_agent_22222222-2222-4222-8222-222222222222', __NOW__ - 4000, __NOW__ - 3000,
   '{"type":"tool","callID":"call_11","tool":"Grep","state":{"status":"running","input":{"pattern":"glm"},"time":{"start":__NOW__ - 4000}}}'),
  ('p-sub3-read', 'm-sub3-a1', 'sess_subagent_agent_33333333-3333-4333-8333-333333333333', __NOW__ - 6000, __NOW__ - 5000,
   '{"type":"tool","callID":"call_12","tool":"Read","state":{"status":"running","input":{"file_path":"/work/gamma/A.swift"},"time":{"start":__NOW__ - 6000}}}'),
  ('p-sub4-read', 'm-sub4-a1', 'sess_subagent_agent_44444444-4444-4444-8444-444444444444', __NOW__ - 7000, __NOW__ - 6000,
   '{"type":"tool","callID":"call_13","tool":"Read","state":{"status":"running","input":{"file_path":"/work/gamma/B.swift"},"time":{"start":__NOW__ - 7000}}}'),
  ('p-sub5-read', 'm-sub5-a1', 'sess_subagent_agent_55555555-5555-4555-8555-555555555555', __NOW__ - 8000, __NOW__ - 7000,
   '{"type":"tool","callID":"call_14","tool":"Read","state":{"status":"running","input":{"file_path":"/work/gamma/C.swift"},"time":{"start":__NOW__ - 8000}}}');

-- s-draft: finished, and its folder is ZCode's own.
INSERT INTO message (id, session_id, time_created, time_updated, data) VALUES
  ('m-draft-prompt', 's-draft', __NOW__ - 50000, __NOW__ - 50000,
   '{"role":"user","time":{"created":__NOW__ - 50000},"semantics":{"kind":"user_prompt"}}'),
  ('m-draft-a1', 's-draft', __NOW__ - 46000, __NOW__ - 45000,
   '{"role":"assistant","modelId":"GLM-5.4","providerId":"glm","time":{"created":__NOW__ - 46000,"completed":__NOW__ - 45000}}');
