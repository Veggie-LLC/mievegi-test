# 見えベジ（テスト版）

新しい見えベジ（旧チョクバイGO!）の売場一覧のテスト用ページです。本番（veggie.co.jp）とは別です。

- 掲載する直売所：`stores.js` のID一覧
- データ：本番のFirestoreから読み取り専用で取得（書き込みはしません）
- 「本日は終了しました」・30分ルール・営業時間の判定は、今のサイト（Webリポジトリの `plugins/library/businessHour.js`・`camera.js`）と同じルールです
- 祝日判定：`japanese-holidays` 1.0.9（今のサイトと同じ版）
