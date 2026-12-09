#!/usr/bin/env python3
"""Tests for claude-gh (rendered into tests/.build by tests/render.sh) and the gh wrapper
in front of it: which identity a command gets, @me, the token cache, the JWT, and the
wrapper end to end with a fake gh."""
import importlib.machinery, importlib.util, json, os, shutil, subprocess, sys, tempfile, time, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILT = ROOT / "tests" / ".build" / "claude-gh"
WRAPPER = ROOT / "dot_local" / "bin" / "executable_gh"
sys.dont_write_bytecode = True
_loader = importlib.machinery.SourceFileLoader("claude_gh", str(BUILT))
G = importlib.util.module_from_spec(importlib.util.spec_from_loader("claude_gh", _loader))
_loader.exec_module(G)


def decide(cmd, cwd="unstable-studios", env=None):
    return G.decide(cmd.split(), env=env or {}, cwd_owner_fn=lambda: cwd)[0]


class Decide(unittest.TestCase):
    def test_org_repo_from_cwd_is_app(self):
        for cmd in ("issue comment 5 --body hi", "pr create --fill", "issue edit 3 --add-label bug",
                    "pr merge 4 --squash", "label create x", "pr review 4 --comment -b ok"):
            self.assertEqual(decide(cmd), "app", cmd)

    def test_other_owner_is_mike(self):
        self.assertEqual(decide("issue comment 5 --body hi", cwd="mkhnsn"), "mike")
        self.assertEqual(decide("issue comment 5 --body hi", cwd=None), "mike")

    def test_repo_flag_wins_over_cwd(self):
        self.assertEqual(decide("issue view 1 -R unstable-studios/echo-core", cwd="mkhnsn"), "app")
        self.assertEqual(decide("issue view 1 --repo=mkhnsn/dotfiles"), "mike")
        self.assertEqual(decide("issue view 1 -Rmkhnsn/dotfiles"), "mike")
        self.assertEqual(decide("issue view 1 -R github.com/Unstable-Studios/x", cwd=None), "app")

    def test_other_hosts_are_mike(self):
        for cmd in ("issue view 1 -R ghe.example.com/unstable-studios/x",
                    "issue view 1 -R https://evil.example/github.com/unstable-studios/x",
                    "pr view https://evil.example/github.com/unstable-studios/x/pull/1",
                    "issue view 1 -R unstable-studios"):
            self.assertEqual(decide(cmd, cwd=None), "mike", cmd)
        self.assertEqual(decide("issue list", env={"GH_HOST": "ghe.example.com"}), "mike")
        self.assertEqual(decide("issue list", cwd=None, env={"GH_REPO": "ghe.example.com/unstable-studios/x"}), "mike")

    def test_approve_and_admin_spellings(self):
        for cmd in ("pr review 4 --approve=true", "pr review 4 -ab ok", "pr merge 4 --admin=true"):
            self.assertEqual(decide(cmd), "mike", cmd)

    def test_url_argument(self):
        self.assertEqual(decide("pr view https://github.com/mkhnsn/dotfiles/pull/3"), "mike")
        self.assertEqual(decide("pr view https://github.com/unstable-studios/x/pull/3", cwd=None), "app")

    def test_url_in_text_does_not_name_the_repo(self):
        self.assertEqual(decide("issue comment 5 --body https://github.com/mkhnsn/dotfiles/pull/3"), "app")

    def test_gh_repo_env(self):
        self.assertEqual(decide("issue list", cwd=None, env={"GH_REPO": "unstable-studios/x"}), "app")

    def test_mike_only(self):
        for cmd in ("auth status", "pr review 4 --approve", "pr review 4 -a", "pr merge 4 --admin --squash",
                    "search prs --author @me", "repo create x", "workflow run ci.yml", "run rerun 5",
                    "pr status", "project list", "gist create f", "status", "--version", ""):
            self.assertEqual(decide(cmd), "mike", cmd)

    def test_forced(self):
        self.assertEqual(decide("auth status", env={"CLAUDE_GH_AS": "app"}), "app")
        self.assertEqual(decide("issue comment 1 -b x", env={"CLAUDE_GH_AS": "mike"}), "mike")

    def test_api(self):
        self.assertEqual(decide("api repos/unstable-studios/x/issues/1/comments -f body=hi", cwd=None), "app")
        self.assertEqual(decide("api -X POST /repos/mkhnsn/dotfiles/issues/1/labels"), "mike")
        self.assertEqual(decide("api repos/{owner}/{repo}/pulls"), "app")
        self.assertEqual(decide("api orgs/unstable-studios/members", cwd=None), "mike")
        self.assertEqual(decide("api user --jq .login"), "mike")
        self.assertEqual(decide("api -H Accept:x repos/mkhnsn/x/pulls"), "mike")
        self.assertEqual(decide("api --hostname ghe.example.com repos/unstable-studios/x"), "mike")

    def test_api_past_the_apps_permissions(self):
        for cmd in ("api -X POST repos/unstable-studios/x/actions/workflows/ci.yml/dispatches",
                    "api -X PUT repos/unstable-studios/x/actions/secrets/FOO",
                    "api -X POST repos/unstable-studios/x/actions/runs/5/rerun",
                    "api repos/unstable-studios/x/branches/main/protection",
                    "api -X PATCH repos/unstable-studios/x -f description=y",
                    "api repos/unstable-studios/x/pulls/1/reviews -f event=APPROVE",
                    "api graphql -f query=mutation{addPullRequestReview(input:{event:APPROVE})}"):
            self.assertEqual(decide(cmd), "mike", cmd)
        self.assertEqual(decide("api repos/unstable-studios/x"), "app")
        self.assertEqual(decide("api repos/unstable-studios/x/actions/runs"), "app")

    def test_project_flags(self):
        for cmd in ("issue create -t x --project Board", "issue edit 1 --add-project=Board",
                    "pr edit 2 --remove-project Board"):
            self.assertEqual(decide(cmd), "mike", cmd)

    def test_repo_arguments(self):
        self.assertEqual(decide("repo view --json name mkhnsn/dotfiles"), "mike")
        self.assertEqual(decide("repo view unstable-studios/x --json name", cwd=None), "app")
        self.assertEqual(decide("repo clone x"), "mike")
        self.assertEqual(decide("repo view --json name"), "app")
        self.assertEqual(decide("issue transfer 3 mkhnsn/dotfiles"), "mike")
        self.assertEqual(decide("issue transfer 3 unstable-studios/y"), "app")
        self.assertEqual(decide("label clone mkhnsn/dotfiles"), "mike")
        self.assertEqual(decide("issue view 1 -R unstable-studios/x https://github.com/mkhnsn/y/issues/1"), "mike")

    def test_api_graphql(self):
        self.assertEqual(decide("api graphql -f query={viewer{login}}"), "mike")
        self.assertEqual(decide("api graphql -F owner=mkhnsn -f query=q", cwd="unstable-studios"), "mike")
        self.assertEqual(G.decide(["api", "graphql", "-f", 'query={repository(owner:"unstable-studios",name:"x"){id}}'],
                                  env={}, cwd_owner_fn=lambda: None)[0], "app")
        self.assertEqual(decide("api graphql -f query=q"), "app")


class ReplaceMe(unittest.TestCase):
    def test_user_flags(self):
        got = G.replace_me(["issue", "edit", "1", "--add-assignee", "@me", "--assignee=@me,bob",
                            "-b", "@me stays", "--", "@me"], "mike")
        self.assertEqual(got, ["issue", "edit", "1", "--add-assignee", "mike", "--assignee=mike,bob",
                               "-b", "@me stays", "--", "@me"])

    def test_search(self):
        self.assertEqual(G.replace_me(["pr", "list", "--search", "author:@me is:open"], "m"),
                         ["pr", "list", "--search", "author:m is:open"])
        self.assertEqual(G.replace_me(["pr", "list", "-S=review-requested:@me"], "m"),
                         ["pr", "list", "-S=review-requested:m"])

    def test_pr_list_author(self):
        self.assertEqual(G.replace_me(["pr", "list", "--author", "@me"], "m"), ["pr", "list", "--author", "m"])


class CwdOwner(unittest.TestCase):
    def fake(self, remotes, resolved=""):
        def run(cmd, **_):
            a = cmd[1:]
            out = {"remote": "\n".join(remotes),
                   "config": resolved}.get(a[0], "")
            if a[:2] == ["remote", "get-url"]:
                out = remotes[a[2]] if isinstance(remotes, dict) else ""
            return subprocess.CompletedProcess(cmd, 0 if out else 1, out, "")
        return run

    def test_origin(self):
        r = {"origin": "git@github.com:unstable-studios/echo-core.git"}
        self.assertEqual(G.cwd_owner(self.fake(r)), "unstable-studios")
        r = {"origin": "ssh://git@github.com/unstable-studios/echo-core.git"}
        self.assertEqual(G.cwd_owner(self.fake(r)), "unstable-studios")
        r = {"origin": "git@gitlab.com:unstable-studios/x.git"}
        self.assertIsNone(G.cwd_owner(self.fake(r)))

    def test_upstream_before_origin(self):
        r = {"origin": "https://github.com/mkhnsn/fork.git", "upstream": "https://github.com/unstable-studios/x"}
        self.assertEqual(G.cwd_owner(self.fake(r)), "unstable-studios")

    def test_set_default(self):
        r = {"origin": "git@github.com:unstable-studios/x.git", "upstream": "git@github.com:other/x.git"}
        self.assertEqual(G.cwd_owner(self.fake(r, "remote.origin.gh-resolved base")), "unstable-studios")

    def test_set_default_to_a_parent_repo(self):
        r = {"origin": "git@github.com:mkhnsn/x.git"}
        self.assertEqual(G.cwd_owner(self.fake(r, "remote.origin.gh-resolved unstable-studios/x")), "unstable-studios")

    def test_not_a_repo(self):
        self.assertIsNone(G.cwd_owner(self.fake({})))


class Token(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.old = os.environ.get("XDG_CACHE_HOME")
        os.environ["XDG_CACHE_HOME"] = self.tmp
        self.calls = 0

    def tearDown(self):
        shutil.rmtree(self.tmp)
        if self.old is None:
            os.environ.pop("XDG_CACHE_HOME")
        else:
            os.environ["XDG_CACHE_HOME"] = self.old

    def mint(self, expires_in=3600):
        def m():
            self.calls += 1
            return "tok%d" % self.calls, int(time.time()) + expires_in
        return m

    def test_cached_until_near_expiry(self):
        self.assertEqual(G.token(self.mint()), "tok1")
        self.assertEqual(G.token(self.mint()), "tok1")
        self.assertEqual(self.calls, 1)
        mode = (Path(self.tmp) / "claude-gh" / "token.json").stat().st_mode & 0o777
        self.assertEqual(mode, 0o600)
        self.assertEqual(G.token(self.mint(), now=time.time() + 3600 - G.MIN_LEFT + 1), "tok2")

    def test_failure_waits_before_retrying(self):
        def fail():
            self.calls += 1
            raise G.MintError("couldn't read CLAUDE_GH_CLIENT_ID from Doppler (dotfiles/base)")
        with self.assertRaises(G.MintError):
            G.token(fail)
        with self.assertRaises(G.MintError) as e:
            G.token(fail)
        self.assertEqual(self.calls, 1)
        self.assertIn("CLAUDE_GH_CLIENT_ID", str(e.exception))
        self.assertEqual(G.token(self.mint(), now=time.time() + G.RETRY_AFTER + 1), "tok2")
        self.assertFalse((Path(self.tmp) / "claude-gh" / "failed").exists())

    def test_mint_calls(self):
        seen = []
        def call(method, path, jwt):
            seen.append((method, path, jwt))
            return {"id": 42} if method == "GET" else {"token": "ghs_x", "expires_at": "2026-12-08T18:00:00Z"}
        tok, exp = G.mint(get=lambda n: {"CLAUDE_GH_CLIENT_ID": "7", "CLAUDE_GH_APP_KEY": "k"}[n],
                          sign=lambda i, k: "jwt-%s-%s" % (i, k), call=call)
        self.assertEqual(seen, [("GET", "/orgs/unstable-studios/installation", "jwt-7-k"),
                                ("POST", "/app/installations/42/access_tokens", "jwt-7-k")])
        self.assertEqual((tok, exp), ("ghs_x", 1796752800))


@unittest.skipUnless(shutil.which("openssl"), "openssl")
class Jwt(unittest.TestCase):
    def test_signature_verifies(self):
        d = tempfile.mkdtemp()
        try:
            key, pub = Path(d, "k.pem"), Path(d, "p.pem")
            subprocess.run(["openssl", "genrsa", "-out", str(key), "2048"], check=True, capture_output=True)
            subprocess.run(["openssl", "rsa", "-in", str(key), "-pubout", "-out", str(pub)], check=True, capture_output=True)
            jwt = G.app_jwt("123", key.read_text(), now=1000)
            h, p, s = jwt.split(".")
            pad = lambda x: x + "=" * (-len(x) % 4)
            from base64 import urlsafe_b64decode
            self.assertEqual(json.loads(urlsafe_b64decode(pad(h))), {"alg": "RS256", "typ": "JWT"})
            self.assertEqual(json.loads(urlsafe_b64decode(pad(p))), {"iat": 940, "exp": 1540, "iss": "123"})
            Path(d, "sig").write_bytes(urlsafe_b64decode(pad(s)))
            Path(d, "in").write_text(h + "." + p)
            r = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(pub), "-signature",
                                str(Path(d, "sig")), str(Path(d, "in"))], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        finally:
            shutil.rmtree(d)

    def test_bad_key(self):
        with self.assertRaises(G.MintError):
            G.app_jwt("1", "not a key")


class Wrapper(unittest.TestCase):
    """gh -> claude-gh -> a fake real gh that prints its args and whether GH_TOKEN is set."""

    def setUp(self):
        self.t = Path(tempfile.mkdtemp())
        (self.t / "bin").mkdir()
        (self.t / "real").mkdir()
        shutil.copy(WRAPPER, self.t / "bin" / "gh")
        shutil.copy(BUILT, self.t / "bin" / "claude-gh")
        fake = self.t / "real" / "gh"
        fake.write_text('#!/bin/sh\necho "token=${GH_TOKEN:-none} args=$*"\n')
        for f in (self.t / "bin" / "gh", self.t / "bin" / "claude-gh", fake):
            f.chmod(0o755)
        self.cache = self.t / "cache" / "claude-gh"

    def tearDown(self):
        shutil.rmtree(self.t)

    def run_gh(self, *args, **env):
        base = {"HOME": str(self.t), "XDG_CACHE_HOME": str(self.t / "cache"),
                "PATH": "%s:%s:/usr/bin:/bin" % (self.t / "bin", self.t / "real")}
        base.update(env)
        return subprocess.run([str(self.t / "bin" / "gh"), *args], cwd=str(self.t), env=base,
                              capture_output=True, text=True)

    def cache_token(self):
        self.cache.mkdir(parents=True)
        (self.cache / "token.json").write_text(json.dumps({"token": "ghs_app", "expires_at": time.time() + 3000}))
        (self.cache / "login").write_text("mkhnsn\n")

    def test_outside_claude_is_plain_gh(self):
        self.cache_token()
        r = self.run_gh("issue", "list", "-R", "unstable-studios/x")
        self.assertEqual(r.stdout.strip(), "token=none args=issue list -R unstable-studios/x")

    def test_org_repo_runs_as_app(self):
        self.cache_token()
        r = self.run_gh("issue", "edit", "1", "-R", "unstable-studios/x", "--add-assignee", "@me", CLAUDECODE="1")
        self.assertEqual(r.stdout.strip(), "token=ghs_app args=issue edit 1 -R unstable-studios/x --add-assignee mkhnsn")
        self.assertEqual(r.stderr, "")

    def test_other_repo_runs_as_mike(self):
        self.cache_token()
        r = self.run_gh("issue", "list", "-R", "mkhnsn/dotfiles", "--author", "@me", CLAUDECODE="1")
        self.assertEqual(r.stdout.strip(), "token=none args=issue list -R mkhnsn/dotfiles --author @me")

    def test_existing_token_wins(self):
        self.cache_token()
        r = self.run_gh("issue", "list", "-R", "unstable-studios/x", CLAUDECODE="1", GH_TOKEN="mine")
        self.assertEqual(r.stdout.strip(), "token=mine args=issue list -R unstable-studios/x")

    def test_no_token_refuses_a_write_as_mike(self):
        # No doppler on PATH.
        r = self.run_gh("issue", "comment", "1", "-R", "unstable-studios/x", "-b", "hi", CLAUDECODE="1")
        self.assertEqual(r.returncode, 1)
        self.assertEqual(r.stdout.strip(), "")
        self.assertIn("no Unstable Studios Claude sessions token (the Doppler CLI isn't installed). "
                      "Not running this as Mike", r.stderr)
        self.assertIn("CLAUDE_GH_AS=mike", r.stderr)

    def test_no_token_runs_a_read_as_mike_and_says_so(self):
        r = self.run_gh("issue", "view", "1", "-R", "unstable-studios/x", CLAUDECODE="1")
        self.assertEqual(r.stdout.strip(), "token=none args=issue view 1 -R unstable-studios/x")
        self.assertIn("running this read as Mike", r.stderr)

    def test_no_token_mike_forced_runs_a_write(self):
        r = self.run_gh("issue", "comment", "1", "-R", "unstable-studios/x", "-b", "hi",
                        CLAUDECODE="1", CLAUDE_GH_AS="mike")
        self.assertEqual(r.stdout.strip(), "token=none args=issue comment 1 -R unstable-studios/x -b hi")

    def test_broken_python_falls_back_to_plain_gh(self):
        self.cache_token()
        py = self.t / "bin" / "python3"
        py.write_text("#!/bin/sh\nexit 1\n")
        py.chmod(0o755)
        r = self.run_gh("issue", "list", "-R", "unstable-studios/x", CLAUDECODE="1")
        self.assertEqual(r.stdout.strip(), "token=none args=issue list -R unstable-studios/x")
        self.assertIn("running gh as Mike", r.stderr)

    def test_which(self):
        r = subprocess.run([sys.executable, str(BUILT), "--which", "pr", "review", "1", "--approve"],
                           capture_output=True, text=True)
        self.assertEqual(r.stdout.strip(), "mike (approvals are Mike's)")



class ReadsOnly(unittest.TestCase):
    def test_reads(self):
        for args in (["issue", "view", "1"], ["pr", "list"], ["pr", "diff", "2"], ["pr", "checks", "3"],
                     ["run", "watch", "4"], ["release", "download", "v1"], ["repo", "clone", "o/r"],
                     ["api", "repos/o/r/pulls"], ["api", "-X", "GET", "repos/o/r"],
                     ["api", "graphql", "-f", "query=query { repository(owner:\"o\") { id } }"],
                     ["api", "graphql", "-f", "query=query($o:String!){ repository(owner:$o) { id } }", "-f", "o=x"],
                     ["api", "-i", "repos/o/r/pulls", "--jq", ".[].number"], ["api", "-XGET", "repos/o/r"]):
            self.assertTrue(G.reads_only(args), args)

    def test_writes(self):
        for args in ([], ["issue", "comment", "1", "-b", "x"], ["issue", "edit", "1", "--add-label", "claude"],
                     ["pr", "create"], ["pr", "merge", "1"], ["issue", "close", "1", "-c", "done"],
                     ["label", "create", "x"], ["api", "-X", "POST", "repos/o/r/issues/1/comments"],
                     ["api", "repos/o/r/issues/1/comments", "-f", "body=x"],
                     ["api", "repos/o/r/issues/1/labels", "--input=-"],
                     ["api", "graphql", "-f", "query=mutation { addComment(input:{}) { clientMutationId } }"],
                     # From review: attached values, repeated and clustered methods, loose graphql.
                     ["api", "repos/o/r/issues/1/comments", "-fbody=hi"],
                     ["api", "repos/o/r/issues/1/comments", "-Fbody=hi"],
                     ["api", "-X", "GET", "-X", "PUT", "repos/o/r/pulls/1/merge"],
                     ["api", "-iXPOST", "repos/o/r/issues/1/comments"],
                     ["api", "repos/o/r/issues/1/comments", "-f", "body=hi", "--jq", "graphql"],
                     ["api", "graphql", "-F", "query=@m.graphql"],
                     ["api", "graphql", "-F", "query=@-"],
                     ["api", "graphql", "--input", "m.json"],
                     ["api", "--method=POST", "repos/o/r/issues"], ["api", "-XPOST", "repos/o/r/issues"],
                     ["api", "--field=body=x", "repos/o/r/issues/1/comments"]):
            self.assertFalse(G.reads_only(args), args)

if __name__ == "__main__":
    unittest.main()
