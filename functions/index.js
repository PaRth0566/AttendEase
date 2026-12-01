const functions = require('firebase-functions/v1');

exports.deleteAccountData = functions
  .runWith({ failurePolicy: true })
  .auth.user()
  .onDelete(async ({ uid }) => {
    const { getApps, initializeApp } = require('firebase-admin/app');
    const { getFirestore, Timestamp } = require('firebase-admin/firestore');
    if (getApps().length === 0) initializeApp();
    const db = getFirestore();
    const account = db.collection('users').doc(uid);
    const transfer = db.collection('data_transfers').doc(uid);
    const reports = db.collection('bug_reports').where('uid', '==', uid);
    const deletion = db.collection('account_deletions').doc(uid);

    // Tokens issued before account deletion may still be valid for an hour.
    // Block their writes before deleting any account data.
    await db.batch()
      .set(deletion, { expiresAt: Timestamp.fromMillis(Date.now() + 24 * 60 * 60 * 1000) })
      .delete(account)
      .delete(transfer)
      .commit();

    // Each successful batch disappears from the next query. Retrying the
    // event after a partial failure therefore resumes without a cursor.
    while (true) {
      const page = await reports.limit(400).get();
      if (page.empty) break;
      const batch = db.batch();
      for (const report of page.docs) batch.delete(report.ref);
      await batch.commit();
    }
  });
