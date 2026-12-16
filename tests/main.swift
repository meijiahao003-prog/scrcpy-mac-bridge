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
let net = "192.168.0.2:5555 device model:phone transport_id:2"
let cases:[(String,String?)] = [
    (usb,"serial"), (usb+"\n"+net,"serial"), (net,nil),
    ("serial device transport_id:3",nil),("other device usb:1",nil),("serial offline usb:1",nil),
    ("serial unauthorized usb:1",nil),(usb+"\n"+usb,nil),("",nil)
]
for (text,cable) in cases {precondition(keyboardCandidate(text,hash:"serial")==cable)}
print(states.count,"lock tests passed,", cases.count, "USB checks passed")
