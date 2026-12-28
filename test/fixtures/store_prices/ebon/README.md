Synthetic receipt texts for `EbonReceiptParser`.

None of these is a real Edeka eBon: they imitate the usual German
till-receipt layout, as text the PDF extractor might return. The `edeka_*`
ones follow features reported from Edeka receipts and the text of real REWE eBon
PDFs (`€` before amounts, `Posten:` count, payment, change and tax lines
after the total); names and addresses are made up and the sums add up.
When a real eBon is available, add its extracted text here (with personal
data such as payment card digits removed) and a test next to the synthetic
ones.
