echo '{"input":"わたしのなまえはあそうたろうです","context":"あなたが好きなアニメはなんですか？","zenzai":{"weight":"/path/to/model.gguf","version":3}}' | .build/release/azookey-cli | jq
echo '{"input":"わたしのなまえはあそうたろうです"}' | .build/release/azookey-cli | jq
