#pragma once

#include "precomp.h"

namespace verqis::setup {

class Window;

/// The window as UI Automation sees it: a drawn surface whose buttons,
/// switches and links a screen reader can still find, name and press.
class AutomationRoot : public IRawElementProviderSimple,
                       public IRawElementProviderFragment,
                       public IRawElementProviderFragmentRoot {
 public:
  explicit AutomationRoot(Window* window) : window_(window) {}

  void Detach() { window_ = nullptr; }
  void Changed(bool structure);
  void ToggleChanged(int index, bool on);

  Window* window() const { return window_; }
  IRawElementProviderFragment* Child(int accessible);
  int AccessibleCount() const;
  int ToAccessible(int element) const;
  int ToElement(int accessible) const;

  IFACEMETHODIMP_(ULONG) AddRef() override;
  IFACEMETHODIMP_(ULONG) Release() override;
  IFACEMETHODIMP QueryInterface(REFIID riid, void** object) override;

  IFACEMETHODIMP get_ProviderOptions(ProviderOptions* options) override;
  IFACEMETHODIMP GetPatternProvider(PATTERNID pattern, IUnknown** provider) override;
  IFACEMETHODIMP GetPropertyValue(PROPERTYID property, VARIANT* value) override;
  IFACEMETHODIMP get_HostRawElementProvider(IRawElementProviderSimple** provider) override;

  IFACEMETHODIMP Navigate(NavigateDirection direction, IRawElementProviderFragment** element) override;
  IFACEMETHODIMP GetRuntimeId(SAFEARRAY** id) override;
  IFACEMETHODIMP get_BoundingRectangle(UiaRect* rect) override;
  IFACEMETHODIMP GetEmbeddedFragmentRoots(SAFEARRAY** roots) override;
  IFACEMETHODIMP SetFocus() override;
  IFACEMETHODIMP get_FragmentRoot(IRawElementProviderFragmentRoot** root) override;

  IFACEMETHODIMP ElementProviderFromPoint(double x, double y, IRawElementProviderFragment** element) override;
  IFACEMETHODIMP GetFocus(IRawElementProviderFragment** element) override;

 private:
  std::atomic<ULONG> references_{1};
  Window* window_;
};

}  // namespace verqis::setup
