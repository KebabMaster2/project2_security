from django import forms

class SearchForm(forms.Form):
    q = forms.CharField(max_length=100, required=False)

class FeedbackForm(forms.Form):
    message = forms.CharField(max_length=500, widget=forms.Textarea)
