/* テスト用データベース（veggielcc-development）への接続。本番には一切つながりません。 */
firebase.initializeApp({
  apiKey: 'AIzaSyBUfHKOQRvA2ZxlCt-H2TAfZ4cdiKtg3CA',
  authDomain: 'veggielcc-development.firebaseapp.com',
  projectId: 'veggielcc-development',
  storageBucket: 'veggielcc-development.appspot.com',
  messagingSenderId: '921828997889',
  appId: '1:921828997889:web:68d7c9ebd6c6ca73513900'
});
window.DEV = {
  auth: firebase.auth(),
  db: firebase.firestore(),
  login() { return firebase.auth().signInWithPopup(new firebase.auth.GoogleAuthProvider()); },
  logout() { return firebase.auth().signOut(); },
  userRef(uid) { return firebase.firestore().doc('users/' + uid); },
  now() { return firebase.firestore.FieldValue.serverTimestamp(); },
  esc(s) { return String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); },
  fmt(ts) { if (!ts) return ''; const d = ts.toDate ? ts.toDate() : new Date(ts);
    return `${d.getMonth() + 1}/${d.getDate()} ${d.getHours()}:${String(d.getMinutes()).padStart(2, '0')}`; }
};
