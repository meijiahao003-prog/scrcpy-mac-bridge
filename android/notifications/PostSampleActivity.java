package local.scrcpy.phone;
public final class PostSampleActivity extends android.app.Activity {
    @Override protected void onCreate(android.os.Bundle state) {
        super.onCreate(state);
        try { DemoActivity.post(this); } catch (RuntimeException error) { android.util.Log.i("MirrorSample",error.getClass().getSimpleName()); }
        finish();
    }
}
