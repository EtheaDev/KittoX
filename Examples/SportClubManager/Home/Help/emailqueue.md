---
areas: segreteria
---
# Messaggi in uscita

Nel [menu amministratore](/administrator_menu), alla voce Gestione Email, si trovano i messaggi in uscita: le email automatiche di [Sport Club Manager](/start), in attesa di invio o già inviate. Il server le invia da solo, pochi secondi dopo che sono state create; un messaggio che non parte viene ritentato più volte, a intervalli crescenti, e poi resta **Fallito** con l'errore.

### Finestra elenco con filtro di ricerca

Sul pannello di ricerca è possibile indicare i "filtri" di ricerca:

- Ricerca libera: (Ricerca su destinatario e oggetto)

- Stato:
- In coda: in attesa di invio
- Inviate
- Fallite: non inviate dopo tutti i tentativi
- Annullate

- Tipo mail: (Ricerca sul tipo mail)
- Mail approvazione iscrizione
- Mail di conferma pagamento
- Mail notifica visita medica
- Mail di richiesta accesso nuovo utente
- Mail richiesta nuova password
- Mail ricevuta per detrazioni fiscali disponibile
- Mail richiesta iscrizione
- Mail richiesta pagamento
- Mail iscrizione rifiutata
- Mail rifiuto pagamento
- Mail cambio password

Sulla toolbar è possibile effettuare le operazioni di:

- ![](./images/view_record.png) Visualizzazione del [messaggio](/emailqueue_emailqueue)
- Riprova: rimette in coda un messaggio Fallito, che il server riprova a inviare
- Annulla: annulla un messaggio In coda o Fallito, che non verrà più inviato
- ![](./images/refresh.png) Aggiornamento elenco (refresh)
- ![](./images/help.png) Guida in linea

Le email che contengono una password (nuova password, accesso nuovo utente) sono riservate: dopo l'invio il loro testo viene tolto dalla coda.

![Elenco](./images/codamail.png)
