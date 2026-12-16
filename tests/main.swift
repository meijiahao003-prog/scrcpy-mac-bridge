import Foundation
func digest(_ s:String)-> String { s }
func adb(_ args:String...)->String{ fatalError("no real connection") }
func matches(_ s:String)->Bool{ false }
let phoneHash = "serial"
let states:[(String,PhoneLock)] = [
    ("0\ndeviceLocked=1\nshowingAndNotOccluded=true",.locked),
    ("0\ndeviceLocked=1\nshowingAndNotOccluded=false",.locked),
    ("0\ndeviceLocked=0\nshowingAndNotOccluded=true",.unlocked),
    ("0\ndeviceLocked=0\nshowing=true",.unknown),
    ("0\ndeviceLocked=1\nshowing=true",.locked),
    ("0\ndeviceLocked=0\nshowing=false\nshowingAndNotOccluded=true",.unlocked),
    ("0\ndeviceLocked=0\nshowingAndNotOccluded=false",.unlocked),
    ("0\ndeviceLocked=0",.unlocked),
    ("128\ndeviceLocked=0",.unknown), ("",.unknown),("0\ninvalid",.unknown)
]
for (text,state) in states {precondition(PhoneLock.parse(text)==state)}
let usb = "serial device usb:123 model:phone transport_id:1"
let net = "192.0.2.1:5555 device model:phone transport_id:2"
let cases:[(String,String?)] = [
    (usb,"serial"), (usb+"\n"+net,"serial"), (net,nil),
    ("serial device transport_id:3",nil),("other device usb:1",nil),("serial offline usb:1",nil),
    ("serial unauthorized usb:1",nil),(usb+"\n"+usb,nil),("",nil)
]
for (text,cable) in cases {precondition(keyboardCandidate(text,hash:"serial")==cable)}
print(states.count,"lock tests passed,", cases.count, "USB checks passed")

let epoch = Date(timeIntervalSince1970: 1000)
func time(_ s: Int) -> Date { epoch.addingTimeInterval(Double(s)) }
var recovery = Recovery()
var checks = 0
func check(_ value: Bool) { precondition(value); checks += 1 }
check(!recovery.connected(notifications:true,at:time(0)).notice)
check(!recovery.offline)
recovery.requestWindow(at:time(1))
for (offset,delay) in [2,4,8,15,30,30,30].enumerated() {
    recovery.failed("timeout",at:time(offset+1))
    check(recovery.delay == delay)
}
check(recovery.since == time(1) && recovery.failures == 7)
var cold = Recovery()
cold.requestWindow(at:time(0))
cold.failed("offline",at:time(0))
let firstConnect = cold.connected(notifications:true,at:time(4))
check(!firstConnect.notice && firstConnect.window)
let first = recovery.connected(notifications:true,at:time(20))
check(first.window && first.notice && first.seconds == 19)
check(!recovery.wantsWindow(at:time(21)) && recovery.failures == 0)
check(!recovery.connected(notifications:true,at:time(21)).notice)
recovery.lost("dropped",at:time(22))
recovery.requestWindow(at:time(23))
recovery.cancelWindow()
let flapping = recovery.connected(notifications:true,at:time(30))
check(!flapping.window && !flapping.notice)
recovery.failed("lost",at:time(60))
recovery.requestWindow(at:time(60))
check(recovery.wantsWindow(at:time(179)))
check(!recovery.wantsWindow(at:time(181)))
let delayed = recovery.connected(notifications:true,at:time(200))
check(!delayed.window && delayed.notice)
recovery.lost("lost",at:time(230))
check(!recovery.connected(notifications:false,at:time(300)).notice)
recovery.lost("lost",at:time(301))
let background = recovery.connected(notifications:true,at:time(302))
check(background.notice && !background.window)
check(recovery.restored == time(302))
recovery.lost("offline",at:time(400))
check(recovery.delay == 2 && recovery.failures == 0)
for (offset,wait) in [4,8,15,30,30].enumerated() {
    recovery.failed("timeout",at:time(402+offset))
    check(recovery.delay == wait)
}
check(recovery.connected(notifications:true,at:time(440)).seconds == 40)
check(recovery.delay == 2)
print(checks,"recovery checks passed")
let windowCases: [(Int,Bool,Bool,PhoneLock,WindowRecovery)] = [
    (2,true,true,.locked,.wait), (20,true,true,.unknown,.wait),
    (30,true,true,.unlocked,.show), (30,false,true,.unlocked,.cancel),
    (30,true,false,.unlocked,.cancel), (121,true,true,.unlocked,.cancel),
    (-10,true,true,.unlocked,.cancel)
]
for (offset,enabled,verified,state,expected) in windowCases {
    precondition(WindowRecovery.decide(until:time(120),at:time(offset),
                                      allowed:enabled,verified:verified,state:state) == expected)
}
print(windowCases.count, "window recovery checks passed")

let unlocked = "serial\n0\ndeviceLocked=0\nshowing=false"
precondition(PhoneLock.verifiedStatus(unlocked,expected:"serial") == .unlocked)
precondition(PhoneLock.verifiedStatus(unlocked,expected:"other") == nil)
precondition(PhoneLock.verifiedStatus("",expected:"serial") == nil)
for response in ["serial\n0\ndeviceLocked=0", "serial\n1\ndeviceLocked=0\nshowing=false",
                 "serial\n0\ndeviceLocked=0\nshowing=true", unlocked+"\nextra"] {
    precondition(PhoneLock.verifiedStatus(response,expected:"serial") == .unknown)
}
for (state,ready,age,allowed) in [(PhoneLock.unlocked,true,0.5,true),(.locked,true,0.1,false),
                                  (.unknown,true,0.1,false),(.unlocked,true,0.51,false),
                                  (.unlocked,true,-1,false),(.unlocked,false,0.1,false)] {
    precondition(WindowReadiness.canLaunch(state:state,encryptedAndReady:ready,age:age) == allowed)
}
precondition(WindowReadiness.pollDelay(elapsed:10,keyboard:false)==0.18)
precondition(WindowReadiness.pollDelay(elapsed:20,keyboard:false)==0.34)
precondition(WindowReadiness.pollDelay(elapsed:40,keyboard:false)==0.7)
precondition(WindowReadiness.pollDelay(elapsed:40,keyboard:true)==0.18)
print("Device identity, partial response, readiness and polling checks passed")
