package dev.granin.app;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.ParcelFileDescriptor;

import java.io.FileNotFoundException;
import java.io.IOException;

public final class AutoTrackingDiagnosticsProvider extends ContentProvider {
    private static final int SHELL_UID = 2000;
    private static final String JOURNAL_PATH = "/journal";

    @Override public boolean onCreate() {
        return true;
    }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode)
            throws FileNotFoundException {
        enforceShell();
        if (!"r".equals(mode) || !JOURNAL_PATH.equals(uri.getEncodedPath())) {
            throw new FileNotFoundException("Expected read-only diagnostics journal");
        }
        try {
            byte[] snapshot = AutoTrackingDiagnostics.readJournal(getContext());
            return openPipeHelper(uri, "application/json", null, snapshot,
                    (output, ignoredUri, mime, options, bytes) -> {
                        try (var stream = new ParcelFileDescriptor.AutoCloseOutputStream(output)) {
                            stream.write(bytes);
                        } catch (IOException ignored) {
                            // The reader can close the pipe before consuming the snapshot.
                        }
                    });
        } catch (Exception failure) {
            throw new FileNotFoundException("Diagnostics journal unavailable");
        }
    }

    @Override public String getType(Uri uri) {
        enforceShell();
        return JOURNAL_PATH.equals(uri.getEncodedPath()) ? "application/json" : null;
    }

    @Override public Cursor query(Uri uri, String[] projection, String selection,
            String[] selectionArgs, String sortOrder) {
        throw new UnsupportedOperationException();
    }

    @Override public Uri insert(Uri uri, ContentValues values) {
        throw new UnsupportedOperationException();
    }

    @Override public int update(Uri uri, ContentValues values, String selection,
            String[] selectionArgs) {
        throw new UnsupportedOperationException();
    }

    @Override public int delete(Uri uri, String selection, String[] selectionArgs) {
        throw new UnsupportedOperationException();
    }

    private static void enforceShell() {
        if (Binder.getCallingUid() != SHELL_UID) {
            throw new SecurityException("Diagnostics access requires the ADB shell");
        }
    }
}
