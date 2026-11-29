%dw 2.0
// Reponse CNAM -> message Camunda "reponseCnam" correle sur la variable bordereauId (interfaces.md section 6)
output application/json
---
{
    messageName: "reponseCnam",
    correlationKeys: {
        bordereauId: { value: payload.bordereauId, "type": "String" }
    },
    processVariables: {
        decisionCnam: { value: payload.decision, "type": "String" },
        motifRejet: { value: payload.motif, "type": "String" }
    }
}
