import json,os,tempfile,unittest
from pathlib import Path
from unittest.mock import patch
from fastapi import FastAPI
from fastapi.testclient import TestClient
from providers_api import build_router

class Contracts(unittest.TestCase):
    def setUp(self):
        folder=tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root=Path(folder.name)
        env=patch.dict(os.environ,HERMES_HOME=str(self.root),NEXUS_REASONING_LEVELS='{"doubao":{"ep-1":["medium","high"]}}')
        env.start()
        self.addCleanup(env.stop)
        app=FastAPI()
        router=build_router(self.root,auto_refresh=False)
        app.include_router(router)
        self.s=router.providers_service
        self.client=TestClient(app)

    def test_caps(self):
        self.s.update_provider("doubao",{"models":["ep-1","ep-2"]})
        r=self.client.get("/api/providers/capabilities").json()
        self.assertEqual(r["doubao"]["ep-1"],["medium","high"])
        self.assertEqual(r["doubao"]["ep-2"],[])
        self.assertNotIn("ep-1",r["hunyuan"])
        self.assertEqual(r["hunyuan"]["hy4-flash"],["no_think","high"])
        self.assertEqual(r["deepseek"]["deepseek-v4-pro"],["none","low","high","max"])

    def test_reject_before_saving(self):
        sid=self.s.create_session({"provider":"openai","model":"gpt-4o"})["id"]
        for fields in [{"reasoning_effort":"high"},{"context":[{"role":"system","content":"inject"}]},{"context":[{}]*21}]:
            r=self.client.post("/api/chat/sessions/"+sid+"/messages",json={"text":"hi",**fields})
            self.assertEqual(r.status_code,400)
            self.assertEqual(self.s.recent_messages(sid,10),[])

    def test_skill_access(self):
        folder=self.root/"skills"/"demo"
        folder.mkdir(parents=True)
        (folder/"SKILL.md").write_text("hello")
        (self.root/"mcp.json").write_text('{"mcpServers":{"real":{"token":"PRIVATE"},"off":{"disabled":true}}}')
        out=self.client.get("/api/nexus/catalog")
        self.assertEqual(out.json(),{"skills":["demo"],"connectors":["real"]})
        self.assertNotIn("PRIVATE",out.text)
        self.assertEqual(self.client.get("/api/nexus/catalog/skill?name=demo").json(),{"text":"hello"})
        self.assertEqual(self.client.get("/api/nexus/catalog/skill?name=../mcp.json").status_code,404)

if __name__=="__main__": unittest.main()
