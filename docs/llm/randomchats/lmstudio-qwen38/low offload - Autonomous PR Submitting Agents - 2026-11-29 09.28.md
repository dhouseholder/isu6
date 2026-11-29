# Autonomous PR Submitting Agents
Model: qwen3.8-27b-turbo-fable-cold-fusion-735-882-heretic-uncensored-neo-coder-max-mtp@q4_k_m
Created: 11/29/2026, 9:21:05 AM
Exported from: LM Studio 0.4.29+2

### User
How can I have multiple agents autonomously submit PRs to a github repository?

### Assistant
The user wants to know how to set up multiple autonomous agents that can submit pull requests (PRs) to a GitHub repository. This is a practical DevOps/automation question. Let me think through the key components:

1. **Authentication**: Each agent needs credentials to push code and create PRs
2. **Isolation**: Agents shouldn't interfere with each other's work
3. **Workflow**: How agents discover tasks, make changes, and submit PRs
4. **Coordination**: Preventing duplicate/conflicting PRs

Let me outline a comprehensive approach covering different architectures:

**Option 1: GitHub Actions-based (simplest)**
- Use scheduled or triggered workflows
- Each workflow runs as an agent
- Uses `GITHUB_TOKEN` for auth

**Option 2: Separate bot accounts with SSH keys**
- Create dedicated GitHub user accounts for each agent
- Generate SSH key pairs, add public keys to repo
- Agents clone, work, push to feature branches, create PRs via API

**Option 3: Fine-grained PATs (Personal Access Tokens)**
- Create separate tokens per agent with specific scopes
- Use `gh` CLI or GitHub REST/GraphQL API

**Key considerations:**
- Branch naming conventions to avoid collisions
- Rate limiting on GitHub API
- PR template and labeling for traceability
- Conflict resolution strategy
- Notification system

Let me provide a practical, step-by-step guide with code examples. I'll focus on the most robust approach (separate bot accounts + API) while mentioning simpler alternatives.

I should include:
1. Architecture overview
2. Setup steps (accounts, keys, permissions)
3. Agent workflow pseudocode/example
4. GitHub API calls for creating PRs
5. Best practices for coordination
6. Example using `gh` CLI and/or Python requests

Let me write this out clearly with actionable examples.

Here's a comprehensive approach to running multiple autonomous agents that submit PRs:

## Architecture Overview

```
Agent 1 (bot-acc-1) ──┐
Agent 2 (bot-acc-2) ──┼──&gt; GitHub Repo &lt;── Human reviewers
Agent N (bot-acc-N) ──┘      │
                    PRs merge here
```

## Step 1: Create Dedicated Bot Accounts

Create separate GitHub accounts for each agent to isolate permissions and track contributions.

**For organization repos:** Add bots as members with appropriate roles.

## Step 2: Authentication Setup (Choose One)

### Option A: SSH Keys (Recommended for git operations)
```bash
# On each agent machine
ssh-keygen -t ed25519 -C "agent-1@bots" -f ~/.ssh/agent1_key -N ""

# Add public key to GitHub account settings → SSH keys
cat ~/.ssh/agent1_key.pub  # Copy and add to GitHub
```

### Option B: Fine-grained Personal Access Tokens (PATs)
Create tokens at `github.com/settings/tokens` with scopes:
- `repo` (full repo access) or specific fine-grained permissions
- Each agent gets its own token stored in environment variables

## Step 3: Agent Workflow Template

Here's a Python example using the GitHub API and git CLI:

```python
import os
import subprocess
import requests
from datetime import datetime

class PR_Agent:
    def __init__(self, name, repo_url, branch_prefix):
        self.name = name
        self.repo_url = repo_url  # e.g., "https://github.com/org/repo.git"
        self.branch_prefix = branch_prefix  # e.g., "agent-1/"
        self.token = os.environ[f"{name.upper()}_GITHUB_TOKEN"]
        
    def run(self, task):
        """Complete workflow: clone → work → PR"""
        timestamp = datetime.now().strftime("%Y%m%d-%H%M%S")
        branch_name = f"{self.branch_prefix}{task}-{timestamp}"
        
        # 1. Clone repo (shallow for speed)
        self._git(f"clone --depth=1 {self.repo_url} work_dir")
        os.chdir("work_dir")
        
        # 2. Create feature branch
        self._git(f"checkout -b {branch_name}")
        
        # 3. Agent does its work (modify files, run tests)
        self.do_work(task)
        
        # 4. Commit changes
        self._git("add .")
        commit_msg = f"[{self.name}] {task}"
        self._git(f'commit -m "{commit_msg}"')
        
        # 5. Push branch
        auth_url = self.repo_url.replace(
            "https://github.com/", 
            f"https://{self.token}@github.com/"
        )
        self._git(f"push {auth_url} {branch_name}")
        
        # 6. Create PR via API
        pr_info = self.create_pr(branch_name, task)
        return pr_info
    
    def create_pr(self, branch, title):
        """Create pull request using GitHub REST API"""
        owner, repo = self.repo_url.rstrip("/").split("/")[-2:]
        
        headers = {
            "Authorization": f"Bearer {self.token}",
            "Accept": "application/vnd.github.v3+json"
        }
        
        data = {
            "title": f"[{self.name}] {title}",
            "body": self.generate_pr_body(title),
            "head": branch,
            "base": "main",  # or your default branch
            "draft": False
        }
        
        response = requests.post(
            f"https://api.github.com/repos/{owner}/{repo}/pulls",
            headers=headers,
            json=data
        )
        response.raise_for_status()
        return response.json()
    
    def generate_pr_body(self, title):
        return f"""
## Automated PR by {self.name}

### Changes
- {title}

### Verification
- [ ] Tests pass
- [ ] No conflicts with main

*Generated automatically at {datetime.now().isoformat()}*
"""
    
    def do_work(self, task):
        """Override in subclass with actual agent logic"""
        raise NotImplementedError
    
    def _git(self, command):
        result = subprocess.run(
            f"git {command}", shell=True, 
            capture_output=True, text=True
        )
        if result.returncode != 0:
            raise RuntimeError(f"Git failed: {result.stderr}")
        return result.stdout

# Example usage
class CodeFixAgent(PR_Agent):
    def do_work(self, task):
        # Your agent logic here (e.g., run linter, fix issues)
        pass

agent = CodeFixAgent("fixer-bot", "https://github.com/org/repo", "fixes")
pr = agent.run("fix-type-errors")
print(f"PR created: {pr['html_url']}")
```

## Step 4: Coordination Strategies

### Prevent Duplicate Work
```python
# Check existing PRs before starting
def has_open_pr_for_task(self, task):
    owner, repo = self.repo_url.rstrip("/").split("/")[-2:]
    headers = {"Authorization": f"Bearer {self.token}"}
    
    response = requests.get(
        f"https://api.github.com/repos/{owner}/{repo}/pulls",
        params={"state": "open"},
        headers=headers
    )
    
    for pr in response.json():
        if task.lower() in pr["title"].lower():
            return True
    return False
```

### Branch Naming Convention
- `agent-{name}/{task-type}-{timestamp}` 
- Example: `fixer-bot/type-errors/20241215-143022`

### Rate Limiting
GitHub API limits: 5,000 requests/hour per token. Add delays between agents or use exponential backoff.

## Step 5: Running Multiple Agents in Parallel

```bash
# Using GNU parallel or similar
parallel -j 4 ./run_agent.sh ::: agent1 agent2 agent3 agent4

# Or with Python multiprocessing
from concurrent.futures import ThreadPoolExecutor

agents = [Agent1(), Agent2(), Agent3()]
with ThreadPoolExecutor(max_workers=3) as executor:
    results = executor.map(lambda a: a.run(task), agents)
```

## Alternative: GitHub Actions-Based Agents

For simpler setups, use scheduled workflows instead of separate accounts:

```yaml
# .github/workflows/agent-1.yml
name: Agent 1 - Code Cleanup
on:
  schedule:
    - cron: '0 */6 * * *'  # Every 6 hours
jobs:
  cleanup:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          token: ${{ secrets.AGENT_1_TOKEN }}
      - name: Run cleanup agent
        run: |
          # Your agent script here
          python agents/cleanup.py
      - name: Create PR if changes exist
        uses: peter-evans/create-pull-request@v6
        with:
          token: ${{ secrets.AGENT_1_TOKEN }}
          commit-message: "[agent-1] Automated cleanup"
          title: "[Agent 1] Code cleanup"
          branch: agent-1/cleanup-${{ github.run_id }}
```

## Best Practices

1. **Label PRs**: Add labels like `automated`, `bot-agent` for easy filtering
2. **Require reviews**: Configure branch protection so bot PRs still need approval
3. **Monitor failures**: Set up alerts when agents fail to create PRs
4. **Idempotent operations**: Design agents so re-running doesn't cause issues
5. **Test in fork first**: Validate agent behavior on a test repo before production

## Tools That Can Help

- [`gh` CLI](https://cli.github.com/) - Official GitHub command-line tool
- [`pygithub`](https://github.com/PyGithub/PyGithub) - Python GitHub API library
- [`hub`](https://github.com/github/hub) - Git extension for GitHub
- [Probot](https://probot.github.io/) - Framework for building GitHub apps

Would you like me to elaborate on any specific part, such as the coordination logic or a particular agent type?
