"""Optional: same macOS emulator with PyObjC.  pip install pyobjc-framework-CoreBluetooth
python macos_emulator_pyobjc.py [count]   (grant Bluetooth permission to Terminal)"""
import random, struct, sys
from datetime import datetime
import objc
from Foundation import NSObject, NSData, NSRunLoop, NSDate, NSTimer
import CoreBluetooth as CB

NAME = 'BLESmart_HEM7600T-EMU'

def encode(sys_, dia, pulse, when=None):
    when = when or datetime.now()
    return (bytes([0x1E]) + struct.pack('<HHH', sys_, dia, dia + (sys_ - dia) // 3) +
            struct.pack('<HBBBBB', when.year, when.month, when.day, when.hour, when.minute, when.second) +
            struct.pack('<H', pulse) + bytes([1]) + struct.pack('<H', 0))

class Emu(NSObject):
    def initWithCount_(self, n):
        self = objc.super(Emu, self).init()
        self.count, self.sent, self.timer = n, 0, None
        self.bps, self.bpm, self.bpf = (CB.CBUUID.UUIDWithString_(u) for u in ('1810', '2A35', '2A49'))
        self.pm = CB.CBPeripheralManager.alloc().initWithDelegate_queue_(self, None)
        return self

    def peripheralManagerDidUpdateState_(self, pm):
        if pm.state() != CB.CBManagerStatePoweredOn:
            print('Bluetooth state', pm.state()); return
        self.ch = CB.CBMutableCharacteristic.alloc().initWithType_properties_value_permissions_(
            self.bpm, CB.CBCharacteristicPropertyIndicate, None, CB.CBAttributePermissionsReadable)
        feat = CB.CBMutableCharacteristic.alloc().initWithType_properties_value_permissions_(
            self.bpf, CB.CBCharacteristicPropertyRead, NSData.dataWithBytes_length_(b'\x27\x00', 2), CB.CBAttributePermissionsReadable)
        svc = CB.CBMutableService.alloc().initWithType_primary_(self.bps, True)
        svc.setCharacteristics_([self.ch, feat])
        pm.addService_(svc)

    def peripheralManager_didAddService_error_(self, pm, svc, err):
        pm.startAdvertising_({CB.CBAdvertisementDataLocalNameKey: NAME, CB.CBAdvertisementDataServiceUUIDsKey: [self.bps]})
        print('ADVERTISING', NAME)

    def peripheralManager_central_didSubscribeToCharacteristic_(self, pm, central, ch):
        print('central subscribed')
        self.timer = NSTimer.scheduledTimerWithTimeInterval_target_selector_userInfo_repeats_(5.0, self, 'tick:', None, True)

    def tick_(self, t):
        d = encode(random.randint(108, 118), random.randint(68, 78), random.randint(62, 76))
        self.pm.updateValue_forCharacteristic_onSubscribedCentrals_(NSData.dataWithBytes_length_(d, len(d)), self.ch, None)
        self.sent += 1; print('SENT', self.sent, d.hex())
        if self.sent >= self.count:
            t.invalidate(); self.pm.stopAdvertising(); self.pm.removeAllServices(); print('STOPPED')

if __name__ == '__main__':
    emu = Emu.alloc().initWithCount_(int(sys.argv[1]) if len(sys.argv) > 1 else 3)
    NSRunLoop.mainRunLoop().run()
