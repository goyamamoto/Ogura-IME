"""The shipped reading judge with a branch. The shipped judge is kept as it is (frozen); its top layers, final norm and
head are copied, and only the copies are trained. With r = the branch's score minus the shipped judge's, the score is

    shipped + (r - clamp(r, -tau, tau))

so wherever the branch stays within tau of the shipped judge the score is the shipped judge's exactly, and where it
leaves by more the score moves by what is beyond tau. The branch starts as a copy, so it starts at r = 0."""
import copy
import torch


class Branched(torch.nn.Module):
    def __init__(self, base, layers, tau):
        super().__init__()
        self.base = base.eval()
        for parameter in self.base.parameters():
            parameter.requires_grad_(False)
        self.tau = tau
        self.fork = base.config.num_hidden_layers - layers
        self.layers = copy.deepcopy(base.model.layers[self.fork:])
        self.final_norm = copy.deepcopy(base.model.final_norm)
        self.head = copy.deepcopy(base.head)
        self.classifier = copy.deepcopy(base.classifier)
        for parameter in self.trained():
            parameter.requires_grad_(True)

    def trained(self):
        return [p for part in (self.layers, self.final_norm, self.head, self.classifier) for p in part.parameters()]

    def branch_state(self):
        return {name: value for name, value in self.state_dict().items() if not name.startswith("base.")}

    def parts(self, input_ids, attention_mask):
        """The shipped judge's score, and how far the branch's is from it"""
        model = self.base.model
        with torch.no_grad():
            mask, window = model._update_attention_mask(attention_mask, output_attentions=False)
            positions = torch.arange(input_ids.shape[1], device=input_ids.device).unsqueeze(0)
            hidden = model.embeddings(input_ids=input_ids)
            forked = hidden
            for index, layer in enumerate(model.layers):
                if index == self.fork:
                    forked = hidden
                hidden = layer(hidden, attention_mask=mask, sliding_window_mask=window, position_ids=positions)[0]
            shipped = self.base.classifier(self.base.head(model.final_norm(hidden)[:, 0]))[:, 0]
        hidden = forked
        for layer in self.layers:
            hidden = layer(hidden, attention_mask=mask, sliding_window_mask=window, position_ids=positions)[0]
        branch = self.classifier(self.head(self.final_norm(hidden)[:, 0]))[:, 0]
        return shipped, branch - shipped

    def forward(self, input_ids, attention_mask):
        shipped, r = self.parts(input_ids, attention_mask)
        return shipped + (r - torch.clamp(r, -self.tau, self.tau))
