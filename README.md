# Claude Code skills

Skills for [Claude Code](https://docs.claude.com/en/docs/claude-code/skills).

| Skill | What it does |
|-------|--------------|
| [light-review](light-review/SKILL.md) | Go/no-go on a PR or change: a verdict plus only the problems that truly block it, no nits. |
| [dfa](dfa/SKILL.md) | Rigorous data-flow analysis (taint, mutation, shape, control flows), modeled on LLMDFA and IRIS. |

## Install

Copy a skill's folder into `~/.claude/skills/` (all projects) or `.claude/skills/` (one project):

```bash
git clone https://github.com/russell-rozenbaum/claude-skills
cp -R claude-skills/light-review claude-skills/dfa ~/.claude/skills/
```
