@{
    # URL des services appeles par le processus 2 (seul fichier a modifier pour le reseau).
    # Ces 3 URL sont passees au processus au demarrage (formulaire de demarrage ou ESB Soins).
    # Plan B / tests : tout sur localhost. Demo multi-PC : IP de interfaces.md (voir commentaires).
    CommandesUrl = 'http://localhost:8096'                   # demo : http://192.168.1.13:8096
    StockUrl = 'http://localhost:8094'                       # demo : http://192.168.1.12:8094
    EsbGestionUrl = 'http://localhost:8082/esb-gestion'      # demo : http://192.168.1.13:8082/esb-gestion
    # Faux services pour tester le BPMN seul (node tests/mock_processus2.js)
    MockServiceBaseUrl = 'http://localhost:8091'
}
