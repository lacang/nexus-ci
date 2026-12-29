#if DEBUG && targetEnvironment(simulator)
import Foundation

/// For XCUITest only. No real host, credentials, or production fallback is used.
/// The release build excludes the entire fixture, and Debug requires the
/// explicit launch argument. Other APIClient URLs are denied in fixture mode.
final class NexusSimulatorFixtureProtocol:URLProtocol {
    static var enabled:Bool { ProcessInfo.processInfo.arguments.contains("--nexus-ui-fixture") }
    private static let host="nexus-ui-fixture.invalid"
    private static let cookie="nexus_session=simulator-fixture-only"
    private static let csrf="simulator-fixture-csrf"
    private static let gate=NSLock()
    private static var conversations:[String:[[String:Any]]]=[:]
    private static var created:[String:String]=[:]
    private static let agents:[(id:String,name:String,kind:String)]=[
        ("hermes","Hermes","hermes"),("dsh","云端 DSH","server"),("dsh-mac","Mac DSH","local")
    ]
    override class func canInit(with request:URLRequest)->Bool {enabled}
    override class func canonicalRequest(for request:URLRequest)->URLRequest {request}
    private let loadingGate=NSLock()
    private var stopped=false
    override func stopLoading() {loadingGate.lock();stopped=true;loadingGate.unlock()}
    private var stillLoading:Bool {loadingGate.lock();defer{loadingGate.unlock()};return !stopped}
    private func send(_ data:Data,status:Int=200,headers:[String:String]=["Content-Type":"application/json"]) {
        guard let url=request.url,let response=HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:headers) else {
            client?.urlProtocol(self,didFailWithError:URLError(.badServerResponse));return
        }
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:data)
        client?.urlProtocolDidFinishLoading(self)
    }
    private func json(_ value:[String:Any],status:Int=200,headers:[String:String]=["Content-Type":"application/json"]) {
        guard let data=try? JSONSerialization.data(withJSONObject:value) else {
            client?.urlProtocol(self,didFailWithError:URLError(.badServerResponse));return
        }
        send(data,status:status,headers:headers)
    }
    private func payload()->[String:Any] {
        var data=request.httpBody ?? Data()
        if data.isEmpty,let stream=request.httpBodyStream {
            stream.open();defer{stream.close()}
            var bytes=[UInt8](repeating:0,count:4096)
            let capacity=bytes.count
            while data.count<65_536 {
                let n=stream.read(&bytes,maxLength:capacity)
                if n<=0{break}
                data.append(contentsOf:bytes.prefix(n))
            }
        }
        return (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] ?? [:]
    }
    private func capability(_ agent:String)->[String:Bool] {
        ["list_sessions":true,"read_messages":agent != "dsh-mac",
         "create_session":agent != "dsh-mac","continue_session":true,
         "stop_session":true,"image_input":false,"tool_trace":false,"approval_request":false]
    }
    private func session(_ agent:String,_ id:String,title:String?=nil)->[String:Any] {
        let n=Self.agents.first{$0.id==agent}?.name ?? agent
        return ["id":id,"title":title ?? "模拟器 \(n) 会话","status":"idle","status_known":true,
                "updated_at":"2026-12-28T08:00:00Z"]
    }
    private func history(_ agent:String,_ sid:String)->[[String:Any]] {
        let key=agent+":"+sid
        if let rows=Self.conversations[key]{return rows}
        if sid=="fixture-"+agent {
            return [["id":"fixture-user-"+agent,"role":"user","text":"模拟器测试请求","ts":1760000000000],
                    ["id":"fixture-reply-"+agent,"role":"assistant","text":"模拟器 \(agent) 回执","ts":1760000001000,"duration_ms":2400]]
        }
        return []
    }
    override func startLoading() {
        guard let url=request.url,url.scheme=="https",url.host==Self.host,url.port==nil,url.user==nil,url.password==nil else {
            client?.urlProtocol(self,didFailWithError:URLError(.notConnectedToInternet));return
        }
        let path=url.path
        let method=request.httpMethod ?? "GET"
        if path=="/nexus/api/login" && method=="POST" {
            json(["ok":true,"csrf":Self.csrf,"secure":true],headers:["Content-Type":"application/json","Set-Cookie":Self.cookie+"; Path=/; Secure; HttpOnly"])
            return
        }
        guard request.value(forHTTPHeaderField:"Cookie")==Self.cookie else {json(["detail":"fixture authentication required"],status:401);return}
        if method != "GET",request.value(forHTTPHeaderField:"X-Nexus-CSRF") != Self.csrf {json(["detail":"fixture csrf required"],status:403);return}
        if path=="/nexus/api/me" {json(["authenticated":true,"csrf":Self.csrf,"elevated_remaining":0]);return}
        if path=="/nexus/api/dot/status" {json(["online":true,"agent":"hermes","session_id":"fixture-hermes","session_title":"模拟器 Dot"]);return}
        if path=="/nexus/api/agents" {
            json(["agents":Self.agents.map{["id":$0.id,"name":$0.name,"status":"online"]}]);return
        }
        if path=="/nexus/api/providers" {json(["providers":[]]);return}
        if path=="/nexus/api/nexus/capability-index" && method=="GET" {
            let params=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            let kind=params.first{$0.name=="kind"}?.value ?? "model"
            let items:[[String:Any]]=kind=="model" ? [
                ["id":"model:fixture","kind":"model","name":"模拟器模型线路","source":"隔离测试","status":"configured_unverified","provider_name":"模拟器供应商"],
                ["id":"model:fixture2","kind":"model","name":"模拟器未授权线路","source":"隔离测试","status":"not_authorized"]
            ] : []
            json(["schema_version":1,"revision":"fixture-index","items":items,"total":items.count,"catalog_count":items.count,"next_offset":NSNull(),"warnings":[]])
            return
        }
        if path=="/nexus/api/nexus/server-operator/status" && method=="GET" {
            json(["state":"not_authorized","runner_uid":501,"runner_is_root":false]);return
        }
        if path=="/nexus/api/nexus/server-operator/tasks" && method=="GET" {json(["items":[]]);return}
        if path=="/nexus/api/nexus/experts/catalog" && method=="GET" {
            let params=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
            func param(_ name:String)->String {params.first{$0.name==name}?.value ?? ""}
            let teams=param("kind")=="team",offset=max(0,Int(param("offset")) ?? 0)
            let limit=max(1,min(60,Int(param("limit")) ?? 40))
            let query=param("q"),category=param("category")
            let revision="simulator-fixture-experts"
            if !param("revision").isEmpty && param("revision") != revision {json(["detail":"fixture revision mismatch"],status:409);return}
            let n=teams ? 3 : 45
            var records:[[String:Any]]=[]
            for i in 1...n {
                let name=teams ? "验收专家团 \(i)" : "验收专家 \(i)"
                let group=teams ? "团队验收" : "角色验收"
                if (!query.isEmpty && !name.contains(query)) || (!category.isEmpty && category != group) {continue}
                let roles:[ [String:String] ]=teams
                    ? [["name":"验收研究员","method":"独立检查测试资料"],["name":"验收审阅员","method":"独立核对测试结果"]]
                    : [["name":name,"method":"仅检查模拟器验收资料"]]
                let sha=String(repeating:"a",count:40)
                let source:[String:Any]=["repo":"fixture/experts","path":"fixture.md","revision":sha,"license":"MIT","url":"https://github.com/fixture/experts/blob/"+sha+"/fixture.md","kind":teams ? "team_template":"role_template","note":"模拟器专用虚拟记录，不代表真实项目"]
                records.append(["id":"gh:fixture-"+(teams ? "team":"expert")+"-\(i)","title":name,"category":group,"icon":teams ? "person.3.fill":"person.fill","summary":"模拟器验收用例","roles":roles,"tags":["验收"],"source":source])
            }
            let chunk=Array(records.dropFirst(offset).prefix(limit))
            let next=offset+chunk.count
            json(["schema_version":1,"revision":revision,"experts":45,"teams":3,"rejected":0,
                  "categories":[teams ? "团队验收":"角色验收"],"total":records.count,"items":chunk,"next_offset":next<records.count ? next as Any:NSNull()]);return
        }
        if path=="/nexus/api/events/stream" {
            // Keep the authenticated event stream open, without polling any host.
            if let response=HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"text/event-stream"]) {
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
                client?.urlProtocol(self,didLoad:Data(": fixture heartbeat\n\n".utf8))
            }
            return
        }
        if path=="/nexus/api/agents/hermes/sessions/fixture-hermes/messages" {
            Self.gate.lock();let rows=history("hermes","fixture-hermes");Self.gate.unlock()
            json(["messages":rows]);return
        }
        // Explicit fixture-only Dot turn: allow a genuine live-to-collapsed
        // interaction without any model or network request.
        if path=="/nexus/api/agents/hermes/sessions/fixture-hermes/message",method=="POST" {
            let input=payload(),text=input["text"] as? String ?? "",rid=input["request_id"] as? String ?? ""
            guard UUID(uuidString:rid) != nil else{json(["detail":"fixture turn not covered"],status:400);return}
            if text.contains("audit busy rejection") {json(["detail":"该会话存在未结束的请求或请求编号已经使用","status":"busy"],status:409);return}
            let queueFirst=text.contains("audit queue first")
            let queueSecond=text.contains("audit queue second")
            guard text.contains("audit tool timeline") || queueFirst || queueSecond else{json(["detail":"fixture turn not covered"],status:400);return}
            let reply=queueFirst ? "模拟器第一轮已完成" : queueSecond ? "模拟器排队消息已收到" : "模拟器工具记录已完成"
            let initial:[[String:Any]]=[["type":"delta","text":"模拟器检查资料。"],["type":"tool","name":"read_file","phase":"started"]]
            let final:[[String:Any]]=[["type":"tool","name":"read_file","phase":"completed"],["type":"tool","name":"web_search","phase":"started"],["type":"tool","name":"web_search","phase":"completed"],["type":"delta","text":reply],["type":"done","text":reply]]
            func frames(_ events:[[String:Any]])->Data {
                Data(events.compactMap{try? JSONSerialization.data(withJSONObject:$0)}.compactMap{String(data:$0,encoding:.utf8)}.map{"data: "+$0+"\n\n"}.joined().utf8)
            }
            guard let response=HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"text/event-stream"]) else{return}
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:frames(initial))
            let tail=frames(final)
            DispatchQueue.global().asyncAfter(deadline:.now()+(queueFirst ? 65 : queueSecond ? 1 : 40)){[self] in
                guard stillLoading else{return}
                Self.gate.lock()
                var rows=history("hermes","fixture-hermes")
                rows.append(["role":"user","id":"u-"+rid,"request_id":rid,"text":text,"ts":1760000002000])
                rows.append(["role":"assistant","id":"a-"+rid,"request_id":rid,"text":reply,"ts":1760000003000])
                Self.conversations["hermes:fixture-hermes"]=rows;Self.gate.unlock()
                client?.urlProtocol(self,didLoad:tail);client?.urlProtocolDidFinishLoading(self)
            }
            return
        }
        let prefix="/nexus/api/workbench/v1/agents"
        if path==prefix {
            json(["agents":Self.agents.map{ a in
                ["id":a.id,"name":a.name,"kind":a.kind,"status":"online","status_known":true,"capabilities":capability(a.id)] as [String:Any]
            }]);return
        }
        if path.hasPrefix(prefix+"/") {
            let parts=String(path.dropFirst(prefix.count+1)).split(separator:"/").map(String.init)
            if parts.count>=2,parts[1]=="sessions",Self.agents.contains(where:{$0.id==parts[0]}) {
                let a=parts[0]
                if parts.count==2,method=="GET" {
                    Self.gate.lock();let fresh=Self.created[a];Self.gate.unlock()
                    var rows=[session(a,"fixture-"+a)]
                    if let fresh{rows.insert(session(a,fresh,title:"模拟器新建任务"),at:0)}
                    json(["sessions":rows,"complete":true]);return
                }
                if parts.count==2,method=="POST" {
                    let id="fixture-created-"+a
                    Self.gate.lock();Self.created[a]=id;Self.gate.unlock()
                    json(["accepted":true,"session":session(a,id,title:"模拟器新建任务")]);return
                }
                if parts.count==4 {
                    let sid=parts[2],action=parts[3]
                    if action=="messages",method=="GET" {
                        Self.gate.lock();let rows=history(a,sid);Self.gate.unlock()
                        json(["messages":rows,"complete":true]);return
                    }
                    if action=="state",method=="GET" {
                        json(["session":session(a,sid),"events":[],"complete":true,"next_after":0,"has_more":false]);return
                    }
                    if action=="continue",method=="POST" {
                        let input=payload(),text=input["text"] as? String ?? "",rid=input["request_id"] as? String ?? ""
                        guard !text.isEmpty,!rid.isEmpty else{json(["detail":"fixture request invalid"],status:400);return}
                        let reply="模拟器已收到新消息"
                        Self.gate.lock()
                        var rows=history(a,sid)
                        if rows.contains(where:{($0["request_id"] as? String)==rid}) {
                            Self.gate.unlock();json(["detail":"fixture duplicate request"],status:409);return
                        }
                        rows.append(["role":"user","id":"u-"+rid,"request_id":rid,"text":text,"ts":1760000002000])
                        rows.append(["role":"assistant","id":"a-"+rid,"request_id":rid,"text":reply,"ts":1760000003000])
                        Self.conversations[a+":"+sid]=rows;Self.gate.unlock()
                        let frames:[[String:Any]]=[["type":"meta","request_id":rid],["type":"delta","text":reply],["type":"done","text":reply,"assistant_message_id":"a-"+rid]]
                        let stream=frames.compactMap{try? JSONSerialization.data(withJSONObject:$0)}.compactMap{String(data:$0,encoding:.utf8)}.map{"data: "+$0+"\n\n"}.joined()
                        send(Data(stream.utf8),headers:["Content-Type":"text/event-stream"]);return
                    }
                }
            }
        }
        // Limited fixture endpoints: no simulated success for unimplemented operations.
        json(["detail":"endpoint not covered by simulator fixture"],status:404)
    }
}
#endif
