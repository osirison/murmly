## ADDED Requirements

### Requirement: Only the message is spoken

By default the words of an announcement MUST be only what is taken from the finished turn's message: the marked passage, or the extract when there is none. A sentence naming the agent, the project or the branch MUST NOT be spoken unless the person has turned it on, and then it SHALL come before the message. The diagnostic record, when one is kept, SHALL still name them either way.

#### Scenario: By default only the message is spoken

- **WHEN** a turn ends and the person has not turned the session sentence on
- **THEN** the only words spoken are those taken from the message
- **AND** no agent, project or branch is spoken

#### Scenario: The person has turned the session sentence on

- **WHEN** a turn ends and the person has turned the session sentence on
- **THEN** a sentence naming the agent, the project and the branch is spoken before the message

#### Scenario: The diagnostic record still names them

- **WHEN** a diagnostic record is being kept and the session sentence is not spoken
- **THEN** the record still names the agent, the project and the branch
