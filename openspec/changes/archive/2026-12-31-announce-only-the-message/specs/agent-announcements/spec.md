## ADDED Requirements

### Requirement: Only the message is spoken

By default the announcement MUST be the signal followed by the message, and nothing that names the agent, the project or the branch. A sentence naming them SHALL be spoken before the message only when the person has turned it on. The diagnostic record, when one is kept, SHALL still name them whether or not the sentence is spoken.

#### Scenario: By default only the message follows the signal

- **WHEN** a turn ends and the person has not turned the session sentence on
- **THEN** the signal is produced and only the message follows it
- **AND** no agent, project or branch is spoken

#### Scenario: The person has turned the session sentence on

- **WHEN** a turn ends and the person has turned the session sentence on
- **THEN** a sentence naming the agent, the project and the branch is spoken before the message

#### Scenario: The diagnostic record still names them

- **WHEN** a diagnostic record is being kept and the session sentence is not spoken
- **THEN** the record still names the agent, the project and the branch
