import sys,asyncio,types,tempfile,unittest.mock as m
from pathlib import Path
from livekit.agents import function_tool, Agent
from livekit import rtc
import inspect
assert "destination_identities" in inspect.signature(rtc.LocalParticipant.send_text).parameters
from aiohttp.test_utils import TestClient,TestServer
import jarvis_local as j, jarvis_search as s
async def main():
 for u in ('javascript:alert(1)','https://127.0.0.1','https://localhost','https://a.com@b.com','https://a.com:invalid','http://abc.co','https://a.ts.net','https://127.1','https://foo.local','https://a.com:99999'):
  assert not s.safe_url(u),u
 url='https://www.openai.com/doc?p=1'
 assert s.safe_url(url)
 ann={'type':'url_citation','url':url,'title':'test'}
 doc={'status':'completed','output':[{'type':'message','content':[{'type':'output_text','text':'Fuente [a](https://a.com)','annotations':[ann,ann,dict(ann,url='javascript:x')]}]}]}
 val=s.parse_result('buscar',doc)
 assert len(val['sources'])==1
 with tempfile.TemporaryDirectory() as d:
  with m.patch.object(s,'time',side_effect=[1000,1000,*range(1010,1110,10),88000]):
   s.reserve(Path(d))
   for n in range(11):
    try: s.reserve(Path(d)); assert n not in [0,10]
    except s.SearchError: assert n in [0,10]
   s.reserve(Path(d))
  with m.patch.dict('os.environ',{'LOCALAPPDATA':d}):
   async with TestClient(TestServer(j.make_app("test",lambda room,md:md))) as c:
    assert (await c.post('/search',json={})).status==401
    h={'Authorization':'Bearer test'}
    assert (await c.post('/search',json={},headers=h)).status==400
    assert (await c.post('/search',json={'query':'test'},headers=h)).status==503
    assert (await c.post('/livekit-token',json={'voice':'invalid'},headers=h)).status==400
    res=await c.post('/livekit-token',json={'engine':'openai'},headers=h)
    assert (await res.json())['engine']=='gemini'
    with m.patch.object(j,'openai_key',return_value=''):
     for voice in ('openai','auto'):
      assert (await c.post('/livekit-token',json={'voice':voice},headers=h)).status==422
    with m.patch.dict('os.environ',{'GOOGLE_API_KEY':'test','GEMINI_MODEL':'gemini-3.1-flash-live-preview'}), m.patch.object(j,'openai_key',return_value='sk-test'):
     for voice in ('gemini','openai','auto'):
      res=await c.post('/livekit-token',json={'voice':voice},headers=h)
      payload=await res.json()
      assert payload['voice']==payload['engine']==voice
      model=j.realtime(voice)
      assert model is not None
    for flag in ['enabled','off']:
     res=await c.post('/livekit-token',json={'web':flag},headers=h)
     assert (await res.json()).get('web',False)==(flag=='enabled')
    with m.patch.object(j,'lookup',new=m.AsyncMock(return_value=val)):
     assert await (await c.post('/search',json={'query':'test'},headers=h)).json()==val
 print("OK: auth, query, missing key, opt-in, HTTPS, deduplication, response schema, quota reset")
if __name__ == "__main__":
 assert j.protect(j.protect(b"local-test"),decrypt=True)==b"local-test"
 asyncio.run(main())
