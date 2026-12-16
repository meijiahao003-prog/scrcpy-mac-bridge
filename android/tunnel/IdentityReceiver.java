package local.scrcpy.secure;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

// The desktop provisions only the public certificate digest over authorized USB.
public final class IdentityReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context,Intent i) {
        if (!"local.scrcpy.secure.PIN".equals(i.getAction())) return;
        try { setResult(-1,TunnelIdentity.pin(),null); }
        catch (Exception e) { setResult(1,"unavailable",null); }
    }
}
