# Multi-Agent GitHub PR Automation
Model: qwen3.8-27b-turbo-fable-cold-fusion-735-882-heretic-uncensored-neo-coder-max-mtp@q4_k_m
Created: 11/29/2026, 9:30:39 AM
Exported from: LM Studio 0.4.29+2

### User
How can I have multiple agents autonomously submit PRs to a github repository?

### Assistant
The user wants to know how to set up multiple autonomous agents that can submit pull requests (PRs) to a GitHub repository. This is a practical DevOps/automation question. Let me think through the key components:

1. **Authentication**: Agents need credentials to push code and create PRs via the GitHub API
2. **Isolation**: Each agent should work independently without conflicts
3. **Workflow**: How agents discover tasks, make changes, commit, and submit PRs
4. **Coordination**: Preventing duplicate work or conflicting PRs

Let me outline a comprehensive approach covering different architectures and tools.

Here's a complete architecture for multiple autonomous agents submitting PRs to GitHub:

## 1. Authentication Strategy

**Option A: Individual Bot Accounts (Recommended)**
```bash
# Create separate GitHub accounts: agent-1, agent-2, etc.
# Generate personal access tokens for each
export AGENT_1_TOKEN="ghp_xxx..."
export AGENT_2_TOKEN="ghp_yyy..."
```

**Option B: Single Bot with Branch Namespacing**
```bash
# One bot account, but agents use unique branch prefixes
# agent-1 → feature/agent1-fix-login
# agent-2 → feature/agent2-update-readme
```

## 2. Agent Architecture

### Each Agent's Workflow:
```python
import subprocess
import requests
import json

class GitHubAgent:
    def __init__(self, name, token, repo):
        self.name = name
        self.token = token
        self.repo = repo
        self.headers = {"Authorization": f"token {token}"}
    
    def discover_task(self):
        """Fetch issues or backlog items assigned to this agent"""
        resp = requests.get(
            f"https://api.github.com/repos/{self.repo}/issues",
            headers=self.headers,
            params={"labels": self.name, "state": "open"}
        )
        return resp.json()
    
    def create_branch(self, task_id):
        branch_name = f"agent-{self.name}/{task_id}"
        subprocess.run([
            "git", "fetch", "origin"
        ])
        subprocess.run([
            "git", "checkout", "-b", branch_name, "origin/main"
        ])
        return branch_name
    
    def make_changes(self, task):
        """Agent-specific logic to modify code"""
        pass  # Your agent's work here
    
    def commit_and_push(self, branch_name, message):
        subprocess.run(["git", "add", "."])
        subprocess.run(["git", "commit", "-m", message])
        subprocess.run([
            "git", "push", "origin", branch_name
        ])
    
    def create_pr(self, branch_name, title, body, issue_number=None):
        payload = {
            "title": title,
            "body": body,
            "head": branch_name,
            "base": "main"
        }
        if issue_number:
            payload["body"] += f"\nCloses #{issue_number}"
        
        resp = requests.post(
            f"https://api.github.com/repos/{self.repo}/pulls",
            headers=self.headers,
            json=payload
        )
        return resp.json()
    
    def run(self):
        tasks = self.discover_task()
        for task in tasks:
            branch = self.create_branch(task["number"])
            try:
                self.make_changes(task)
                self.commit_and_push(branch, f"[{self.name}] {task['title']}")
                pr = self.create_pr(
                    branch, 
                    f"[Agent-{self.name}] {task['title']}",
                    f"Automated PR by {self.name}\n\nTask: {task['body']}",
                    task["number"]
                )
                print(f"Created PR: {pr['html_url']}")
            finally:
                subprocess.run(["git", "checkout", "main"])
```

## 3. Running Multiple Agents in Parallel

### Using Docker Containers (Isolation):
```dockerfile
# agent/Dockerfile
FROM python:3.11-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt
COPY . .
CMD ["python", "agent.py"]
```

```bash
# Run 3 agents in parallel
docker run -d --name agent-1 \
  -e AGENT_NAME=frontend \
  -e GITHUB_TOKEN=$AGENT_1_TOKEN \
  -v /tmp/agent-1-repo:/app/repo \
  my-agent-image

docker run -d --name agent-2 \
  -e AGENT_NAME=backend \
  -e GITHUB_TOKEN=$AGENT_2_TOKEN \
  -v /tmp/agent-2-repo:/app/repo \
  my-agent-image

docker run -d --name agent-3 \
  -e AGENT_NAME=docs \
  -e GITHUB_TOKEN=$AGENT_3_TOKEN \
  -v /tmp/agent-3-repo:/app/repo \
  my-agent-image
```

### Using a Task Queue (Better Coordination):
```python
# coordinator.py - distributes work via Redis queue
import redis
r = redis.Redis()

def assign_task(agent_name, task_id):
    r.set(f"agent:{agent_name}:current", task_id)
    r.lpush("task_queue", json.dumps({"agent": agent_name, "task": task_id}))

# Agents pull from queue instead of scanning issues
def get_next_task(agent_name):
    return r.blpop(f"queue:{agent_name}", timeout=60)
```

## 4. Preventing Conflicts

### Branch Protection Rules:
- Require PR reviews before merge
- Require status checks to pass
- Disallow force-pushes

### Agent Coordination Patterns:

**Lock-based (for shared resources):**
```python
import redis
r = redis.Redis()

def acquire_lock(resource, agent_name):
    return r.set(f"lock:{resource}", agent_name, nx=True, ex=300)

def release_lock(resource):
    r.delete(f"lock:{resource}")
```

**File-based ownership:**
- Each agent only modifies files matching its domain
- Use `.agent-config.json` to define ownership:
```json
{
  "frontend": ["src/components/", "src/styles/"],
  "backend": ["api/", "models/"],
  "docs": ["docs/", "README.md"]
}
```

## 5. Example: AI Code Improvement Agents

```python
# ai-agent.py - uses LLM to suggest and implement improvements
import openai

class AICodeAgent(GitHubAgent):
    def make_changes(self, task):
        # Read relevant files
        files = self.find_files_for_task(task)
        
        # Ask AI for improvement suggestions
        prompt = f"""Review this code and suggest improvements:
{self.read_files(files)}

Task context: {task['body']}
"""
        response = openai.ChatCompletion.create(
            model="gpt-4",
            messages=[{"role": "user", "content": prompt}]
        )
        
        # Apply suggested changes
        self.apply_ai_suggestions(response, files)
```

## 6. Monitoring & Observability

```python
# Log all agent activity
import logging
logging.basicConfig(filename=f"agent-{self.name}.log")

def log_action(self, action, details):
    logging.info(json.dumps({
        "timestamp": datetime.now().isoformat(),
        "agent": self.name,
        "action": action,
        "details": details
    }))
```

## 7. Production Setup Checklist

- [ ] Create bot GitHub accounts with appropriate permissions
- [ ] Set up branch protection rules on target repo
- [ ] Configure CI/CD to run tests on agent PRs
- [ ] Implement rate limiting (GitHub API: 5000 req/hr per token)
- [ ] Add retry logic for transient failures
- [ ] Set up alerts for stuck agents or failed PRs
- [ ] Define clear ownership boundaries between agents

## Quick Start Example

```bash
# Simple script to run multiple agents
for agent in frontend backend docs; do
  python agent.py --name $agent --token ${AGENT_${agent^^}_TOKEN} &
done
wait
echo "All agents completed"
```

This architecture scales from a few agents to dozens, with proper isolation and coordination. Start simple with branch namespacing, then add task queues and locks as complexity grows.

### User
how can I have an LM Studio model act as an agent controlled by agent.py

### Assistant
The user wants to connect an LM Studio running local LLM model to the agent architecture I described earlier. LM Studio exposes a local OpenAI-compatible API endpoint (typically at http://localhost:1234/v1).

I need to show how to:
1. Configure the agent to use LM Studio's local endpoint instead of OpenAI's cloud API
2. Handle the differences (no API key needed typically, different base URL)
3. Provide a working example that integrates with the previous agent.py architecture

Key points about LM Studio:
- Default endpoint: http://localhost:1234/v1
- Uses OpenAI-compatible API format
- No API key required by default (or can be set to any value)
- Model name depends on what's loaded in LM Studio

I should provide a concrete, working example that builds on the previous code.

LM Studio exposes an **OpenAI-compatible API** at `http://localhost:1234/v1`, so you can plug it into your agent with minimal changes.

## 1. Start LM Studio and Load Your Model

1. Open LM Studio
2. Download/load a model (e.g., `llama-3.1-8b-instruct`)
3. Click "Start Server" → confirms running at `http://localhost:1234`

## 2. Configure Agent to Use Local Endpoint

```python
# agent.py - LM Studio version
import subprocess
import requests
import json
from datetime import datetime

class LMAgent:
    def __init__(self, name, github_token, repo, lm_url="http://localhost:1234/v1"):
        self.name = name
        self.github_token = github_token
        self.repo = repo
        self.lm_url = lm_url
        self.headers = {
            "Authorization": f"token {github_token}",
            "Content-Type": "application/json"
        }
    
    def ask_model(self, prompt, system="You are a helpful coding assistant."):
        """Query the LM Studio model"""
        resp = requests.post(
            f"{self.lm_url}/chat/completions",
            json={
                "model": "local-model",  # LM Studio ignores this, uses loaded model
                "messages": [
                    {"role": "system", "content": system},
                    {"role": "user", "content": prompt}
                ],
                "temperature": 0.3,
                "max_tokens": 2048
            },
            timeout=120
        )
        resp.raise_for_status()
        return resp.json()["choices"][0]["message"]["content"]
    
    def discover_tasks(self):
        """Find issues labeled for this agent"""
        resp = requests.get(
            f"https://api.github.com/repos/{self.repo}/issues",
            headers=self.headers,
            params={"labels": self.name, "state": "open", "per_page": 5}
        )
        return resp.json()
    
    def create_branch(self, issue_number):
        branch = f"agent-{self.name}/{issue_number}"
        subprocess.run(["git", "fetch", "origin"], check=True)
        subprocess.run(["git", "checkout", "-B", branch, "origin/main"], check=True)
        return branch
    
    def analyze_and_fix(self, issue):
        """Use LM to understand the issue and generate a fix"""
        
        # Step 1: Understand the issue
        analysis_prompt = f"""Analyze this GitHub issue and identify what code changes are needed.

Title: {issue['title']}
Body: {issue['body']}

Respond with:
1. Which files likely need changes
2. What the fix should do
3. Any edge cases to consider"""
        
        analysis = self.ask_model(analysis_prompt)
        print("=== Analysis ===")
        print(analysis)
        
        # Step 2: Generate the actual code change
        # (In real usage, you'd read the relevant files and pass them here)
        fix_prompt = f"""Based on this analysis, generate the specific code changes needed.

Analysis: {analysis}

Provide exact file paths and the code to add/modify."""
        
        fix_plan = self.ask_model(fix_prompt)
        print("=== Fix Plan ===")
        print(fix_plan)
        
        return fix_plan
    
    def apply_changes(self, fix_plan):
        """Apply the changes described by the model"""
        # Parse fix_plan and make actual file edits
        # This is where your domain-specific logic goes
        pass
    
    def commit_and_push(self, branch, message):
        subprocess.run(["git", "add", "-A"], check=True)
        
        # Use git commit with author info
        subprocess.run([
            "git", "commit", "-m", f"[{self.name}] {message}",
            "--author", f"{self.name} &lt;{self.name}@agents.local&gt;"
        ], check=True)
        
        subprocess.run(["git", "push", "origin", branch], check=True)
    
    def create_pr(self, branch, issue):
        """Create pull request via GitHub API"""
        payload = {
            "title": f"[{self.name}] {issue['title']}",
            "body": f"## Automated PR by {self.name}\n\nFixes #{issue['number']}\n\n{issue['body']}",
            "head": branch,
            "base": "main",
            "labels": ["automated", self.name]
        }
        
        resp = requests.post(
            f"https://api.github.com/repos/{self.repo}/pulls",
            headers=self.headers,
            json=payload
        )
        resp.raise_for_status()
        pr = resp.json()
        print(f"Created PR: {pr['html_url']}")
        return pr
    
    def run(self):
        """Main agent loop"""
        print(f"[{self.name}] Starting...")
        
        issues = self.discover_tasks()
        if not issues:
            print("[{}] No tasks found".format(self.name))
            return
        
        for issue in issues[:1]:  # Process one at a time
            print(f"[{self.name}] Working on #{issue['number']}: {issue['title']}")
            
            branch = self.create_branch(issue["number"])
            try:
                fix_plan = self.analyze_and_fix(issue)
                self.apply_changes(fix_plan)
                
                # Check if there are actual changes
                result = subprocess.run(
                    ["git", "diff", "--cached", "--quiet"],
                    capture_output=True
                )
                if result.returncode == 0:
                    print("[{}] No changes to commit".format(self.name))
                    continue
                
                self.commit_and_push(branch, issue["title"])
                self.create_pr(branch, issue)
                
            except Exception as e:
                print(f"[{self.name}] Error: {e}")
            finally:
                subprocess.run(["git", "checkout", "main"])

# Run the agent
if __name__ == "__main__":
    import os
    
    agent = LMAgent(
        name="fixer",
        github_token=os.environ["GITHUB_TOKEN"],
        repo="your-org/your-repo",
        lm_url="http://localhost:1234/v1"  # LM Studio endpoint
    )
    
    agent.run()
```

## 3. Test the Connection First

Before running the full agent, verify LM Studio is reachable:

```python
# test_lm.py
import requests

try:
    resp = requests.post(
        "http://localhost:1234/v1/chat/completions",
        json={
            "model": "test",
            "messages": [{"role": "user", "content": "Say hello"}],
            "max_tokens": 50
        },
        timeout=30
    )
    print("LM Studio connected!")
    print(resp.json()["choices"][0]["message"]["content"])
except Exception as e:
    print(f"Error connecting to LM Studio: {e}")
```

## 4. Run Multiple Agents with Different Models

You can run different agents using different local models:

```bash
# Terminal 1: Agent using llama-3.1-8b (loaded in LM Studio instance 1)
LM_URL=http://localhost:1234/v1 python agent.py --name bugfixer

# Terminal 2: Agent using mistral-7b (loaded in LM Studio instance 2 on different port)
LM_URL=http://localhost:1235/v1 python agent.py --name docwriter
```

## Key Differences from OpenAI API

| Aspect | OpenAI | LM Studio |
|--------|--------|-----------|
| Base URL | `https://api.openai.com/v1` | `http://localhost:1234/v1` |
| API Key | Required | Not required (or any value) |
| Model Name | Must be exact (`gpt-4`) | Ignored, uses loaded model |
| Latency | Network-dependent | Local, faster |
| Cost | Per-token billing | Free after download |

## Tips for Better Results

1. **Use instruct-tuned models** (e.g., `llama-3.1-8b-instruct`, not base)
2. **Set temperature low** (0.1-0.3) for consistent code changes
3. **Provide context**: Pass actual file contents to the model, not just issue descriptions
4. **Use structured prompts**: Ask for JSON output if you need to parse the response programmatically

```python
# Example: Get structured JSON response from LM Studio
prompt = """Analyze this issue and respond with JSON:
{"files": ["path/to/file.py"], "changes": [{"file": "...", "action": "modify", "description": "..."}]}

Issue: {issue_body}"""

response = self.ask_model(prompt)
# Parse the JSON from response
```
